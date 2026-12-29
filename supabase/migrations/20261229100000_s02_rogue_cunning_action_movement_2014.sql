-- D&D 5e 2014 Rogue Cunning Action + player-authoritative tactical movement.
-- The client supplies a path only. S-02 derives the actor from the authenticated member.
-- Scene position, movement budget, turn economy, encounter revision and outbox commit atomically.
BEGIN;

ALTER TABLE gm_combat.combatant_states
  ADD COLUMN IF NOT EXISTS movement_speed_ft integer NOT NULL DEFAULT 30
  CHECK (movement_speed_ft BETWEEN 0 AND 120 AND movement_speed_ft%5=0);

ALTER TABLE gm_combat.turn_economy
  ADD COLUMN IF NOT EXISTS cunning_action_used boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS dash_movement_ft integer NOT NULL DEFAULT 0
    CHECK (dash_movement_ft BETWEEN 0 AND 240 AND dash_movement_ft%5=0),
  ADD COLUMN IF NOT EXISTS diagonal_steps_used integer NOT NULL DEFAULT 0
    CHECK (diagonal_steps_used>=0);

-- Movement speed is copied from the approved combat snapshot, not trusted from the browser.
UPDATE gm_combat.combatant_states
   SET movement_speed_ft=CASE
     WHEN coalesce(sheet_snapshot->>'speed','') ~ '^[0-9]{1,3}$'
       THEN (sheet_snapshot->>'speed')::integer
     WHEN coalesce(sheet_snapshot #>> '{statBlock,speed}','') ~ '^[0-9]{1,3}'
       THEN substring(sheet_snapshot #>> '{statBlock,speed}' from '^[0-9]{1,3}')::integer
     ELSE 30 END
 WHERE movement_speed_ft=30;

-- Newly seeded combatants inherit walking speed from the approved sheet snapshot.
CREATE OR REPLACE FUNCTION gm_combat.sync_combatant_walking_speed_2014()
RETURNS trigger
LANGUAGE plpgsql
SET search_path=pg_catalog
AS $function$
DECLARE
  v_speed_text text;
  v_speed integer;
BEGIN
  IF TG_OP='INSERT' OR NEW.sheet_snapshot IS DISTINCT FROM OLD.sheet_snapshot THEN
    v_speed_text:=coalesce(
      nullif(substring(NEW.sheet_snapshot->>'walkingSpeedFt' from '^[0-9]{1,3}'),''),
      nullif(substring(NEW.sheet_snapshot->>'speedFt' from '^[0-9]{1,3}'),''),
      nullif(substring(NEW.sheet_snapshot->>'speed' from '^[0-9]{1,3}'),''),
      nullif(substring(NEW.sheet_snapshot #>> '{speed,walk}' from '^[0-9]{1,3}'),''),
      nullif(substring(NEW.sheet_snapshot #>> '{speed,walking}' from '^[0-9]{1,3}'),''),
      nullif(substring(NEW.sheet_snapshot #>> '{statBlock,speed}' from '^[0-9]{1,3}'),''),
      nullif(substring(NEW.sheet_snapshot #>> '{statBlock,movement,walk}' from '^[0-9]{1,3}'),'')
    );
    IF v_speed_text IS NOT NULL THEN
      v_speed:=v_speed_text::integer;
      IF v_speed BETWEEN 0 AND 120 AND v_speed%5=0 THEN
        NEW.movement_speed_ft:=v_speed;
      ELSE
        RAISE EXCEPTION 'V5_COMBATANT_WALKING_SPEED_INVALID';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;
ALTER FUNCTION gm_combat.sync_combatant_walking_speed_2014() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.sync_combatant_walking_speed_2014() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER gm_combat_sync_combatant_walking_speed_2014
BEFORE INSERT OR UPDATE OF sheet_snapshot ON gm_combat.combatant_states
FOR EACH ROW EXECUTE FUNCTION gm_combat.sync_combatant_walking_speed_2014();

-- Preserve the real turn seeding function while replacing its disabled zero budget.
DO $patch_seed$
DECLARE
  v_definition text;
  v_old text:=E'    NEW.encounter_id,NEW.room_id,v_round,v_turn_index,v_actor_id,\n    false,false,false,0\n';
  v_new text:=E'    NEW.encounter_id,NEW.room_id,v_round,v_turn_index,v_actor_id,\n    false,false,false,coalesce((SELECT movement_speed_ft FROM gm_combat.combatant_states\n      WHERE room_id=NEW.room_id AND encounter_id=NEW.encounter_id AND actor_id=v_actor_id),0)\n';
BEGIN
  v_definition:=pg_get_functiondef('gm_combat.seed_turn_economy_v1()'::regprocedure);
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'ROGUE_CUNNING_TURN_SEED_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_seed$;

-- Backfill the active combatant's current turn from the approved speed snapshot.
UPDATE gm_combat.turn_economy t
   SET movement_remaining_ft=c.movement_speed_ft,
       revision=t.revision+1,
       updated_at=clock_timestamp()
  FROM gm_combat.combatant_states c
 WHERE c.room_id=t.room_id AND c.encounter_id=t.encounter_id
   AND c.actor_id=t.actor_id AND t.movement_remaining_ft=0
   AND c.movement_speed_ft>0
   AND EXISTS (
     SELECT 1 FROM gm_combat.encounters e
      WHERE e.encounter_id=t.encounter_id AND e.status='active'
        AND coalesce(e.initiative_state->>'current_actor_id',
          e.initiative_state->'order'->t.turn_index->>'actor_id')=t.actor_id
   );

-- Keep movement and per-turn Cunning Action state in sync with the authoritative initiative owner.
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
  -- Preserve the live 2014 Rage end-of-turn lifecycle while refreshing movement.
  v_current_actor gm_combat.combatant_states%ROWTYPE;
  v_rage jsonb;
  v_rage_active boolean:=false;
  v_rage_level integer:=1;
  v_rage_ended boolean:=false;
  v_class_resources jsonb;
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

  -- 2014 Barbarian Rage remains active only while its end-of-turn conditions are met.
  SELECT * INTO v_current_actor FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_turn.actor_id
   FOR UPDATE;
  IF FOUND THEN
    v_rage:=coalesce(v_current_actor.resource_snapshot->'barbarian_rage','{}'::jsonb);
    v_rage_active:=coalesce((v_rage->>'active')::boolean,false);
    IF v_rage_active THEN
      v_rage_level:=coalesce(nullif(v_current_actor.sheet_snapshot->>'level','')::integer,1);
      v_rage_ended:=v_current_actor.hit_points<=0
        OR (v_next_round-coalesce((v_rage->>'started_round')::integer,v_turn.round_no))>=10
        OR (v_rage_level<15
          AND NOT coalesce((v_rage->>'hostile_attack_since_turn_start')::boolean,false)
          AND NOT coalesce((v_rage->>'damage_taken_since_turn_start')::boolean,false));
      IF v_rage_ended THEN
        v_rage:=v_rage||jsonb_build_object('active',false,'benefits_active',false,
          'ended_reason',CASE WHEN v_current_actor.hit_points<=0 THEN 'unconscious'
            WHEN (v_next_round-coalesce((v_rage->>'started_round')::integer,v_turn.round_no))>=10 THEN 'duration'
            ELSE 'inactivity' END,'ended_at',v_now);
      ELSE
        v_rage:=v_rage||jsonb_build_object('hostile_attack_since_turn_start',false,
          'damage_taken_since_turn_start',false);
      END IF;
      UPDATE gm_combat.combatant_states
         SET resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb)||jsonb_build_object('barbarian_rage',v_rage),
             state_revision=state_revision+1,updated_at=v_now
       WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_turn.actor_id;
      IF v_rage_ended AND v_current_actor.actor_type='player' THEN
        UPDATE public.dnd_players
           SET character=jsonb_set(coalesce(character,'{}'::jsonb),'{classResources}',
             coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object('barbarian.rage',
               coalesce(character->'classResources'->'barbarian.rage','{}'::jsonb)
                 ||jsonb_build_object('active',false,'benefitsActive',false)),true)
         WHERE id=v_turn.actor_id::uuid AND room_id=p_room_id AND role='player';
        SELECT character->'classResources' INTO v_class_resources
          FROM public.dnd_players WHERE id=v_turn.actor_id::uuid AND room_id=p_room_id;
        UPDATE gm_s02.bindings
           SET approved_sheet=jsonb_set(coalesce(approved_sheet,'{}'::jsonb),'{classResources}',v_class_resources,true)
         WHERE room_id=p_room_id AND member_id=v_turn.actor_id::uuid
           AND approved_revision=revision;
      END IF;
    END IF;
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
         reaction_used=false,
         two_weapon_attack_eligible=false,sneak_attack_used=false,attack_action_weapon_instance_id=NULL,
         attack_action_attacks_total=1,attack_action_attacks_remaining=0,
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         movement_remaining_ft=coalesce((
           SELECT movement_speed_ft FROM gm_combat.combatant_states
            WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_next_actor
         ),0),
         cunning_action_used=false,dash_movement_ft=0,diagonal_steps_used=0,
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

CREATE TABLE IF NOT EXISTS gm_scene.movement_write_receipts (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id)
);
ALTER TABLE gm_scene.movement_write_receipts OWNER TO postgres;
REVOKE ALL ON TABLE gm_scene.movement_write_receipts FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE gm_scene.movement_write_receipts ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS gm_combat.cunning_action_receipts (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id)
);
ALTER TABLE gm_combat.cunning_action_receipts OWNER TO postgres;
REVOKE ALL ON TABLE gm_combat.cunning_action_receipts FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE gm_combat.cunning_action_receipts ENABLE ROW LEVEL SECURITY;

-- A tile is passable only when the whole creature footprint is in-bounds, on floor,
-- clear of map geometry and clear of every other token/object.
CREATE OR REPLACE FUNCTION gm_scene.movement_cell_open_2014(
  p_room_id uuid,
  p_encounter_id uuid,
  p_scene jsonb,
  p_x integer,
  p_y integer,
  p_size integer,
  p_actor_id text
) RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $function$
DECLARE
  v_type text:=p_scene->>'type';
  v_width integer;
  v_height integer;
  v_cx integer;
  v_cy integer;
  v_grid_row text;
  v_key text;
  v_item jsonb;
  v_rect jsonb;
  v_entity jsonb;
  v_other_id text;
  v_other_x integer;
  v_other_y integer;
  v_other_size integer;
  v_ox double precision;
  v_oy double precision;
  v_radius double precision;
  v_near_x double precision;
  v_near_y double precision;
  v_rx double precision;
  v_ry double precision;
  v_rw double precision;
  v_rh double precision;
BEGIN
  IF jsonb_typeof(p_scene) IS DISTINCT FROM 'object'
     OR p_size NOT BETWEEN 1 AND 4
     OR p_scene->>'settings' IS NULL
     OR p_scene #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_type NOT IN ('orman','magara','han','zindan')
     OR coalesce(p_scene->>'width','') !~ '^[0-9]{1,3}$'
     OR coalesce(p_scene->>'height','') !~ '^[0-9]{1,3}$' THEN
    RETURN false;
  END IF;
  v_width:=(p_scene->>'width')::integer;
  v_height:=(p_scene->>'height')::integer;
  IF p_x<0 OR p_y<0 OR p_x+p_size>v_width OR p_y+p_size>v_height THEN
    RETURN false;
  END IF;

  FOR v_cy IN p_y..p_y+p_size-1 LOOP
    FOR v_cx IN p_x..p_x+p_size-1 LOOP
      IF v_type IN ('magara','zindan') THEN
        v_grid_row:=p_scene #>> ARRAY['geometry','grid',v_cy::text];
        IF v_grid_row IS NULL OR char_length(v_grid_row)<>v_width
           OR substr(v_grid_row,v_cx+1,1) NOT IN ('.',',') THEN
          RETURN false;
        END IF;
      END IF;
      IF v_type='orman' THEN
        FOR v_item IN
          SELECT value FROM jsonb_array_elements(
            coalesce(p_scene #> '{geometry,trees}','[]'::jsonb)
            || coalesce(p_scene #> '{geometry,rocks}','[]'::jsonb)
          ) AS obstacle(value)
        LOOP
          IF coalesce(v_item->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_item->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_item->>'r','') ~ '^[0-9]+(\.[0-9]+)?$' THEN
            v_ox:=(v_item->>'x')::double precision;
            v_oy:=(v_item->>'y')::double precision;
            v_radius:=(v_item->>'r')::double precision;
            v_near_x:=greatest(v_cx::double precision,least(v_ox,v_cx+1.0));
            v_near_y:=greatest(v_cy::double precision,least(v_oy,v_cy+1.0));
            IF power(v_ox-v_near_x,2)+power(v_oy-v_near_y,2)<power(v_radius,2) THEN
              RETURN false;
            END IF;
          END IF;
        END LOOP;
      ELSIF v_type='magara' THEN
        FOR v_item IN SELECT value FROM jsonb_array_elements(
          coalesce(p_scene #> '{geometry,stalagmites}','[]'::jsonb)) AS obstacle(value)
        LOOP
          IF coalesce(v_item->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_item->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_item->>'s','') ~ '^[0-9]+(\.[0-9]+)?$' THEN
            v_ox:=(v_item->>'x')::double precision;
            v_oy:=(v_item->>'y')::double precision;
            v_radius:=(v_item->>'s')::double precision;
            v_near_x:=greatest(v_cx::double precision,least(v_ox,v_cx+1.0));
            v_near_y:=greatest(v_cy::double precision,least(v_oy,v_cy+1.0));
            IF power(v_ox-v_near_x,2)+power(v_oy-v_near_y,2)<power(v_radius,2) THEN
              RETURN false;
            END IF;
          END IF;
        END LOOP;
        FOR v_item IN SELECT value FROM jsonb_array_elements(
          coalesce(p_scene #> '{geometry,crystals}','[]'::jsonb)) AS obstacle(value)
        LOOP
          IF coalesce(v_item->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_item->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND floor((v_item->>'x')::numeric)=v_cx
             AND floor((v_item->>'y')::numeric)=v_cy THEN
            RETURN false;
          END IF;
        END LOOP;
      ELSIF v_type='zindan' THEN
        FOR v_item IN SELECT value FROM jsonb_array_elements(
          coalesce(p_scene #> '{geometry,pillars}','[]'::jsonb)
          || coalesce(p_scene #> '{geometry,chests}','[]'::jsonb)
        ) AS obstacle(value)
        LOOP
          IF coalesce(v_item->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_item->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND floor((v_item->>'x')::numeric)=v_cx
             AND floor((v_item->>'y')::numeric)=v_cy THEN
            RETURN false;
          END IF;
        END LOOP;
        v_rect:=p_scene #> '{geometry,altar}';
        IF jsonb_typeof(v_rect)='object'
           AND coalesce(v_rect->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
           AND coalesce(v_rect->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
           AND coalesce(v_rect->>'w','') ~ '^[0-9]+(\.[0-9]+)?$'
           AND coalesce(v_rect->>'h','') ~ '^[0-9]+(\.[0-9]+)?$'
           AND v_cx < (v_rect->>'x')::double precision+(v_rect->>'w')::double precision
           AND v_cx+1 > (v_rect->>'x')::double precision
           AND v_cy < (v_rect->>'y')::double precision+(v_rect->>'h')::double precision
           AND v_cy+1 > (v_rect->>'y')::double precision THEN
          RETURN false;
        END IF;
      ELSIF v_type='han' THEN
        FOREACH v_key IN ARRAY ARRAY['bar','fireplace','oven','stairs'] LOOP
          v_rect:=p_scene #> ARRAY['geometry',v_key];
          IF jsonb_typeof(v_rect)='object'
             AND coalesce(v_rect->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_rect->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_rect->>'w','') ~ '^[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_rect->>'h','') ~ '^[0-9]+(\.[0-9]+)?$' THEN
            v_rx:=(v_rect->>'x')::double precision;
            v_ry:=(v_rect->>'y')::double precision;
            v_rw:=(v_rect->>'w')::double precision;
            v_rh:=(v_rect->>'h')::double precision;
            IF v_cx < v_rx+v_rw AND v_cx+1 > v_rx
               AND v_cy < v_ry+v_rh AND v_cy+1 > v_ry THEN
              RETURN false;
            END IF;
          END IF;
        END LOOP;
        FOR v_item IN
          SELECT value FROM jsonb_array_elements(
            coalesce(p_scene #> '{geometry,stools}','[]'::jsonb)
            || coalesce(p_scene #> '{geometry,barrels}','[]'::jsonb)
          ) AS obstacle(value)
        LOOP
          IF coalesce(v_item->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_item->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND floor((v_item->>'x')::numeric)=v_cx
             AND floor((v_item->>'y')::numeric)=v_cy THEN
            RETURN false;
          END IF;
        END LOOP;
        FOR v_item IN SELECT value FROM jsonb_array_elements(
          coalesce(p_scene #> '{geometry,tables}','[]'::jsonb)) AS obstacle(value)
        LOOP
          IF coalesce(v_item->>'x','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND coalesce(v_item->>'y','') ~ '^-?[0-9]+(\.[0-9]+)?$'
             AND abs((v_item->>'x')::double precision-(v_cx+0.5))<1.8
             AND abs((v_item->>'y')::double precision-(v_cy+0.5))<1.8 THEN
            RETURN false;
          END IF;
        END LOOP;
      END IF;

      -- Tokens without an actor binding are still physical objects; bound creatures
      -- occupy their authoritative size category, not just a one-cell marker.
      FOR v_entity IN SELECT value FROM jsonb_array_elements(
        coalesce(p_scene->'entities','[]'::jsonb)) AS entity(value)
      LOOP
        v_other_id:=nullif(v_entity->>'actorId','');
        IF v_other_id IS NOT DISTINCT FROM p_actor_id THEN CONTINUE; END IF;
        IF coalesce(v_entity->>'x','') !~ '^[0-9]+$'
           OR coalesce(v_entity->>'y','') !~ '^[0-9]+$' THEN CONTINUE; END IF;
        v_other_x:=(v_entity->>'x')::integer;
        v_other_y:=(v_entity->>'y')::integer;
        v_other_size:=1;
        IF v_other_id IS NOT NULL THEN
          SELECT gm_s02.scene_grid_footprint_cells_2014(c.actor_type,c.sheet_snapshot)
            INTO v_other_size
            FROM gm_combat.combatant_states c
           WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
             AND c.actor_id=v_other_id;
          v_other_size:=coalesce(v_other_size,1);
        END IF;
        IF p_x < v_other_x+v_other_size AND p_x+p_size > v_other_x
           AND p_y < v_other_y+v_other_size AND p_y+p_size > v_other_y THEN
          RETURN false;
        END IF;
      END LOOP;
    END LOOP;
  END LOOP;
  RETURN true;
END;
$function$;

ALTER FUNCTION gm_scene.movement_cell_open_2014(uuid,uuid,jsonb,integer,integer,integer,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.movement_cell_open_2014(uuid,uuid,jsonb,integer,integer,integer,text)
  FROM PUBLIC,anon,authenticated,service_role;

-- Inn wall segments are not obstacles inside a tile; they block crossing between tiles.
CREATE OR REPLACE FUNCTION gm_scene.movement_edge_blocked_2014(
  p_scene jsonb,
  p_from_x integer,
  p_from_y integer,
  p_to_x integer,
  p_to_y integer
) RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog
AS $function$
DECLARE
  v_wall jsonb;
  v_x1 double precision;
  v_y1 double precision;
  v_x2 double precision;
  v_y2 double precision;
  v_ax double precision:=p_from_x+0.5;
  v_ay double precision:=p_from_y+0.5;
  v_bx double precision:=p_to_x+0.5;
  v_by double precision:=p_to_y+0.5;
  v_o1 double precision;
  v_o2 double precision;
  v_o3 double precision;
  v_o4 double precision;
BEGIN
  IF p_scene->>'type'<>'han' THEN RETURN false; END IF;
  FOR v_wall IN SELECT value FROM jsonb_array_elements(
    coalesce(p_scene #> '{geometry,walls}','[]'::jsonb)) AS wall(value)
  LOOP
    IF jsonb_typeof(v_wall)<>'array' OR jsonb_array_length(v_wall)<>4
       OR coalesce(v_wall->>0,'') !~ '^-?[0-9]+(\.[0-9]+)?$'
       OR coalesce(v_wall->>1,'') !~ '^-?[0-9]+(\.[0-9]+)?$'
       OR coalesce(v_wall->>2,'') !~ '^-?[0-9]+(\.[0-9]+)?$'
       OR coalesce(v_wall->>3,'') !~ '^-?[0-9]+(\.[0-9]+)?$' THEN
      CONTINUE;
    END IF;
    v_x1:=(v_wall->>0)::double precision;
    v_y1:=(v_wall->>1)::double precision;
    v_x2:=(v_wall->>2)::double precision;
    v_y2:=(v_wall->>3)::double precision;
    v_o1:=(v_bx-v_ax)*(v_y1-v_ay)-(v_by-v_ay)*(v_x1-v_ax);
    v_o2:=(v_bx-v_ax)*(v_y2-v_ay)-(v_by-v_ay)*(v_x2-v_ax);
    v_o3:=(v_x2-v_x1)*(v_ay-v_y1)-(v_y2-v_y1)*(v_ax-v_x1);
    v_o4:=(v_x2-v_x1)*(v_by-v_y1)-(v_y2-v_y1)*(v_bx-v_x1);
    IF ((v_o1>0 AND v_o2<0) OR (v_o1<0 AND v_o2>0) OR v_o1=0 OR v_o2=0)
       AND ((v_o3>0 AND v_o4<0) OR (v_o3<0 AND v_o4>0) OR v_o3=0 OR v_o4=0)
       AND greatest(least(v_ax,v_bx),least(v_x1,v_x2))
             <= least(greatest(v_ax,v_bx),greatest(v_x1,v_x2))
       AND greatest(least(v_ay,v_by),least(v_y1,v_y2))
             <= least(greatest(v_ay,v_by),greatest(v_y1,v_y2)) THEN
      RETURN true;
    END IF;
  END LOOP;
  RETURN false;
END;
$function$;
ALTER FUNCTION gm_scene.movement_edge_blocked_2014(jsonb,integer,integer,integer,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.movement_edge_blocked_2014(jsonb,integer,integer,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_move_combatant_v1(
  p_code text,
  p_invite text,
  p_request_id uuid,
  p_expected_encounter_revision bigint,
  p_expected_scene_revision bigint,
  p_expected_turn_revision bigint,
  p_path jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_existing gm_scene.movement_write_receipts%ROWTYPE;
  v_request_digest text;
  v_scene_json jsonb;
  v_token jsonb;
  v_token_count integer;
  v_token_index integer;
  v_x integer;
  v_y integer;
  v_next_x integer;
  v_next_y integer;
  v_dx integer;
  v_dy integer;
  v_size integer;
  v_step integer:=0;
  v_diagonal_steps integer;
  v_spent integer:=0;
  v_step_cost integer;
  v_path_count integer;
  v_point jsonb;
  v_open_h boolean;
  v_open_v boolean;
  v_scene_revision bigint;
  v_encounter_revision bigint;
  v_turn_revision bigint;
  v_event_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
  v_result jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_MOVE_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_expected_encounter_revision IS NULL
     OR p_expected_scene_revision IS NULL OR p_expected_turn_revision IS NULL
     OR jsonb_typeof(p_path) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_path) NOT BETWEEN 1 AND 32 THEN
    RAISE EXCEPTION 'S02_MOVE_INPUT_INVALID';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MOVE_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;

  v_request_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
    'encounter_id',v_encounter.encounter_id,
    'expected_encounter_revision',p_expected_encounter_revision,
    'expected_scene_revision',p_expected_scene_revision,
    'expected_turn_revision',p_expected_turn_revision,'path',p_path
  )::text,'UTF8')),'hex');
  SELECT * INTO v_existing FROM gm_scene.movement_write_receipts
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>v_request_digest THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_MOVE_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_existing.result||jsonb_build_object('idempotent_replay',true);
  END IF;
  IF v_encounter.revision<>p_expected_encounter_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_MOVE_ENCOUNTER_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_turn.actor_id<>v_member::text
     OR v_turn.revision<>p_expected_turn_revision
     OR coalesce(v_encounter.initiative_state->>'current_actor_id',
          v_encounter.initiative_state->'order'->v_turn.turn_index->>'actor_id')<>v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MOVE_NOT_CURRENT_TURN');
  END IF;
  IF v_turn.movement_remaining_ft<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MOVE_NO_MOVEMENT_REMAINING');
  END IF;

  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND OR v_state.actor_type<>'player' OR v_state.movement_speed_ft<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MOVE_COMBATANT_NOT_MOVABLE');
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_state.conditions,'[]'::jsonb)) condition(value)
     WHERE lower(coalesce(condition.value->>'condition_id',
       condition.value->>'conditionId',condition.value #>> '{}'))
       IN ('unconscious','paralyzed','petrified','stunned','grappled','restrained')
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MOVE_INCAPACITATED');
  END IF;
  v_size:=gm_s02.scene_grid_footprint_cells_2014(v_state.actor_type,v_state.sheet_snapshot);
  IF v_size IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MOVE_SIZE_UNKNOWN');
  END IF;

  SELECT * INTO v_scene FROM gm_scene.room_scenes
   WHERE room_id=v_room.id FOR UPDATE;
  IF NOT FOUND OR v_scene.revision<>p_expected_scene_revision
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_MOVE_SCENE_REVISION_OR_ENCOUNTER_MISMATCH');
  END IF;

  SELECT count(*),min((ordinality-1)::integer)
    INTO v_token_count,v_token_index
    FROM jsonb_array_elements(v_scene.scene_json->'entities')
         WITH ORDINALITY e(value,ordinality)
   WHERE e.value->>'actorId'=v_member::text;
  IF v_token_count<>1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MOVE_BOUND_TOKEN_REQUIRED');
  END IF;
  SELECT e.value INTO v_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  IF coalesce(v_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MOVE_TOKEN_POSITION_INVALID');
  END IF;
  v_x:=(v_token->>'x')::integer;
  v_y:=(v_token->>'y')::integer;
  IF NOT gm_scene.movement_cell_open_2014(
    v_room.id,v_encounter.encounter_id,v_scene.scene_json,v_x,v_y,v_size,v_member::text
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MOVE_CURRENT_POSITION_INVALID');
  END IF;

  v_path_count:=jsonb_array_length(p_path);
  v_diagonal_steps:=v_turn.diagonal_steps_used;
  FOR v_point IN SELECT value FROM jsonb_array_elements(p_path) LOOP
    v_step:=v_step+1;
    IF jsonb_typeof(v_point) IS DISTINCT FROM 'object'
       OR coalesce(v_point->>'x','') !~ '^[0-9]{1,3}$'
       OR coalesce(v_point->>'y','') !~ '^[0-9]{1,3}$' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_MOVE_PATH_POINT_INVALID');
    END IF;
    v_next_x:=(v_point->>'x')::integer;
    v_next_y:=(v_point->>'y')::integer;
    v_dx:=v_next_x-v_x;
    v_dy:=v_next_y-v_y;
    IF greatest(abs(v_dx),abs(v_dy))<>1 THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_MOVE_PATH_NOT_CONTIGUOUS');
    END IF;
    IF gm_scene.movement_edge_blocked_2014(
      v_scene.scene_json,v_x,v_y,v_next_x,v_next_y
    ) THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_MOVE_WALL_BLOCKED');
    END IF;
    IF v_dx<>0 AND v_dy<>0 THEN
      v_open_h:=gm_scene.movement_cell_open_2014(
        v_room.id,v_encounter.encounter_id,v_scene.scene_json,v_x+v_dx,v_y,v_size,v_member::text
      );
      v_open_v:=gm_scene.movement_cell_open_2014(
        v_room.id,v_encounter.encounter_id,v_scene.scene_json,v_x,v_y+v_dy,v_size,v_member::text
      );
      IF NOT v_open_h AND NOT v_open_v THEN
        RETURN jsonb_build_object('status','rejected','error_code','S02_MOVE_DIAGONAL_CORNER_BLOCKED');
      END IF;
      v_diagonal_steps:=v_diagonal_steps+1;
      v_step_cost:=CASE WHEN v_diagonal_steps%2=0 THEN 10 ELSE 5 END;
    ELSE
      v_step_cost:=5;
    END IF;
    IF NOT gm_scene.movement_cell_open_2014(
      v_room.id,v_encounter.encounter_id,v_scene.scene_json,v_next_x,v_next_y,v_size,v_member::text
    ) THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_MOVE_CELL_BLOCKED');
    END IF;
    v_spent:=v_spent+v_step_cost;
    v_x:=v_next_x;
    v_y:=v_next_y;
  END LOOP;
  IF v_spent>v_turn.movement_remaining_ft THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MOVE_BUDGET_EXCEEDED',
      'required_ft',v_spent,'remaining_ft',v_turn.movement_remaining_ft);
  END IF;

  v_scene_json:=jsonb_set(
    jsonb_set(v_scene.scene_json,ARRAY['entities',v_token_index::text,'x'],to_jsonb(v_x),true),
    ARRAY['entities',v_token_index::text,'y'],to_jsonb(v_y),true
  );
  v_scene_revision:=v_scene.revision+1;
  UPDATE gm_scene.room_scenes
     SET revision=v_scene_revision,scene_json=v_scene_json,
         scene_digest=encode(sha256(convert_to(v_scene_json::text,'UTF8')),'hex'),
         updated_by=v_member,updated_at=clock_timestamp()
   WHERE room_id=v_room.id;
  INSERT INTO gm_scene.scene_revision_events(room_id,revision,request_id,member_id,scene_digest)
  VALUES(v_room.id,v_scene_revision,p_request_id,v_member,
    encode(sha256(convert_to(v_scene_json::text,'UTF8')),'hex'));

  UPDATE gm_combat.turn_economy
     SET movement_remaining_ft=movement_remaining_ft-v_spent,
         diagonal_steps_used=v_diagonal_steps,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_turn_revision;

  v_encounter_revision:=v_encounter.revision+1;
  UPDATE gm_combat.encounters SET revision=v_encounter_revision,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id;

  v_result:=jsonb_build_object(
    'status','committed','request_id',p_request_id,'actor_id',v_member,
    'from',jsonb_build_object('x',(v_token->>'x')::integer,'y',(v_token->>'y')::integer),
    'to',jsonb_build_object('x',v_x,'y',v_y),
    'movement_spent_ft',v_spent,
    'movement_remaining_ft',v_turn.movement_remaining_ft-v_spent,
    'diagonal_steps_used',v_diagonal_steps,
    'scene_revision',v_scene_revision,'turn_revision',v_turn_revision,
    'encounter_revision',v_encounter_revision,'idempotent_replay',false
  );

  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,v_operation_id,v_command_id,v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,
    v_encounter_revision,1,'combatant.moved',v_result,'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,v_encounter.encounter_id,v_encounter.world_id,v_encounter.campaign_id,
    v_room.id,v_encounter_revision,'combatant.moved',
    jsonb_build_object('event_id',v_event_id,'encounter_id',v_encounter.encounter_id,
      'aggregate_revision',v_encounter_revision,'event_type','combatant.moved','movement',v_result),
    'pending'
  );
  INSERT INTO gm_scene.movement_write_receipts(room_id,member_id,request_id,request_digest,result)
  VALUES(v_room.id,v_member,p_request_id,v_request_digest,v_result);
  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_move_combatant_v1(text,text,uuid,bigint,bigint,bigint,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_move_combatant_v1(text,text,uuid,bigint,bigint,bigint,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_move_combatant_v1(text,text,uuid,bigint,bigint,bigint,jsonb) TO authenticated;

CREATE OR REPLACE FUNCTION public.s02_rogue_cunning_action_v1(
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
  v_room public.dnd_rooms;
  v_member uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_existing gm_combat.cunning_action_receipts%ROWTYPE;
  v_request_digest text;
  v_bonus_ft integer;
  v_turn_revision bigint;
  v_encounter_revision bigint;
  v_event_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
  v_result jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_CUNNING_ACTION_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_expected_encounter_revision IS NULL
     OR p_expected_turn_revision IS NULL
     OR p_option IS NULL OR p_option NOT IN ('dash','disengage','hide') THEN
    RAISE EXCEPTION 'S02_CUNNING_ACTION_INPUT_INVALID';
  END IF;
  IF p_option='disengage' THEN
    RETURN jsonb_build_object('status','unavailable',
      'error_code','S02_CUNNING_ACTION_DISENGAGE_REQUIRES_OPPORTUNITY_ATTACK_OWNER');
  ELSIF p_option='hide' THEN
    RETURN jsonb_build_object('status','unavailable',
      'error_code','S02_CUNNING_ACTION_HIDE_REQUIRES_LINE_OF_SIGHT_AND_STEALTH_OWNER');
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_CUNNING_ACTION_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;

  v_request_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
    'encounter_id',v_encounter.encounter_id,'expected_encounter_revision',p_expected_encounter_revision,
    'expected_turn_revision',p_expected_turn_revision,'option',p_option
  )::text,'UTF8')),'hex');
  SELECT * INTO v_existing FROM gm_combat.cunning_action_receipts
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>v_request_digest THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_CUNNING_ACTION_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_existing.result||jsonb_build_object('idempotent_replay',true);
  END IF;
  IF v_encounter.revision<>p_expected_encounter_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_CUNNING_ACTION_ENCOUNTER_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_turn.actor_id<>v_member::text
     OR v_turn.revision<>p_expected_turn_revision
     OR coalesce(v_encounter.initiative_state->>'current_actor_id',
          v_encounter.initiative_state->'order'->v_turn.turn_index->>'actor_id')<>v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_CUNNING_ACTION_NOT_CURRENT_TURN');
  END IF;
  IF v_turn.bonus_action_used OR v_turn.cunning_action_used THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_CUNNING_ACTION_BONUS_ACTION_SPENT');
  END IF;

  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND OR v_state.actor_type<>'player'
     OR lower(coalesce(v_state.sheet_snapshot->>'class','')) NOT IN ('rogue','haydut','düzenbaz')
     OR coalesce(v_state.sheet_snapshot->>'level','') !~ '^[0-9]{1,2}$'
     OR (v_state.sheet_snapshot->>'level')::integer<2 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_CUNNING_ACTION_ROGUE_LEVEL_2_REQUIRED');
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_state.conditions,'[]'::jsonb)) condition(value)
     WHERE lower(coalesce(condition.value->>'condition_id',
       condition.value->>'conditionId',condition.value #>> '{}'))
       IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_CUNNING_ACTION_INCAPACITATED');
  END IF;

  v_bonus_ft:=v_state.movement_speed_ft;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_state.conditions,'[]'::jsonb)) condition(value)
     WHERE lower(coalesce(condition.value->>'condition_id',
       condition.value->>'conditionId',condition.value #>> '{}'))
       IN ('grappled','restrained')
  ) THEN
    v_bonus_ft:=0;
  END IF;

  UPDATE gm_combat.turn_economy
     SET bonus_action_used=true,cunning_action_used=true,
         dash_movement_ft=dash_movement_ft+v_bonus_ft,
         movement_remaining_ft=movement_remaining_ft+v_bonus_ft,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_turn_revision;
  v_encounter_revision:=v_encounter.revision+1;
  UPDATE gm_combat.encounters SET revision=v_encounter_revision,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id;

  v_result:=jsonb_build_object(
    'status','committed','feature','cunning_action','option','dash',
    'request_id',p_request_id,'actor_id',v_member,'bonus_action_used',true,
    'dash_movement_ft',v_bonus_ft,'movement_remaining_ft',v_turn.movement_remaining_ft+v_bonus_ft,
    'turn_revision',v_turn_revision,'encounter_revision',v_encounter_revision,
    'idempotent_replay',false
  );
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,v_operation_id,v_command_id,v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,
    v_encounter_revision,1,'rogue.cunning_action.dash',v_result,'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,v_encounter.encounter_id,v_encounter.world_id,v_encounter.campaign_id,
    v_room.id,v_encounter_revision,'rogue.cunning_action.dash',
    jsonb_build_object('event_id',v_event_id,'encounter_id',v_encounter.encounter_id,
      'aggregate_revision',v_encounter_revision,'event_type','rogue.cunning_action.dash','feature',v_result),
    'pending'
  );
  INSERT INTO gm_combat.cunning_action_receipts(room_id,member_id,request_id,request_digest,result)
  VALUES(v_room.id,v_member,p_request_id,v_request_digest,v_result);
  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_rogue_cunning_action_v1(text,text,uuid,bigint,bigint,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_rogue_cunning_action_v1(text,text,uuid,bigint,bigint,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_rogue_cunning_action_v1(text,text,uuid,bigint,bigint,text) TO authenticated;

-- Minimal player-scoped read model for the class-feature UI.
-- It returns only the caller's turn budget and own bound token, never the roster or NPC state.
CREATE OR REPLACE FUNCTION public.s02_get_player_turn_state_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_token jsonb;
  v_token_count integer;
  v_is_current_turn boolean:=false;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_PLAYER_TURN_STATE_AUTHENTICATED_USER_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','no_active_encounter','member_id',v_member,
      'is_current_turn',false,'scene_revision',0,'own_token',null);
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','turn_economy_missing','member_id',v_member,
      'encounter_id',v_encounter.encounter_id,'encounter_revision',v_encounter.revision,
      'scene_revision',0,'own_token',null);
  END IF;

  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player';
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;

  IF FOUND AND v_scene.room_id IS NOT NULL THEN
    SELECT count(*),(jsonb_agg(e.value ORDER BY e.ordinality)->0)
      INTO v_token_count,v_token
      FROM jsonb_array_elements(coalesce(v_scene.scene_json->'entities','[]'::jsonb))
           WITH ORDINALITY e(value,ordinality)
     WHERE e.value->>'actorId'=v_member::text;
  ELSE
    v_token_count:=0;
  END IF;

  v_is_current_turn:=
    v_turn.actor_id=v_member::text
    AND coalesce(v_encounter.initiative_state->>'current_actor_id',
      v_encounter.initiative_state->'order'->v_turn.turn_index->>'actor_id')=v_member::text;

  RETURN jsonb_build_object(
    'status','ok',
    'member_id',v_member,
    'encounter_id',v_encounter.encounter_id,
    'encounter_revision',v_encounter.revision,
    'turn_id',v_turn.turn_id,
    'turn_revision',v_turn.revision,
    'round',v_turn.round_no,
    'turn_index',v_turn.turn_index,
    'is_current_turn',v_is_current_turn,
    'action_used',v_turn.action_used,
    'bonus_action_used',v_turn.bonus_action_used,
    'reaction_used',v_turn.reaction_used,
    'cunning_action_used',v_turn.cunning_action_used,
    'movement_speed_ft',coalesce(v_state.movement_speed_ft,0),
    'movement_remaining_ft',v_turn.movement_remaining_ft,
    'dash_movement_ft',v_turn.dash_movement_ft,
    'diagonal_steps_used',v_turn.diagonal_steps_used,
    'scene_revision',coalesce(v_scene.revision,0),
    'own_token_bound',coalesce(v_token_count,0)=1,
    'own_token',CASE WHEN v_token_count=1 THEN jsonb_build_object(
      'x',v_token->>'x','y',v_token->>'y','entity_id',v_token->>'id'
    ) ELSE null END
  );
END;
$function$;

ALTER FUNCTION public.s02_get_player_turn_state_v1(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_player_turn_state_v1(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_player_turn_state_v1(text,text) TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
