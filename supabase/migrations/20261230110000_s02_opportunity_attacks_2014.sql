-- D&D 5e 2014 Opportunity Attacks: pause voluntary movement at reach exits,
-- let the GM resolve each eligible reaction, then resume the server-owned path.
BEGIN;

ALTER TABLE gm_combat.turn_economy
  ADD COLUMN IF NOT EXISTS disengage_active boolean NOT NULL DEFAULT false;
COMMENT ON COLUMN gm_combat.turn_economy.disengage_active IS
  'D&D 5e 2014 Disengage: suppress opportunity attacks for the remainder of this turn.';

CREATE TABLE gm_combat.pending_movements_2014 (
  movement_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  mover_actor_id text NOT NULL,
  member_id uuid NOT NULL,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  turn_id uuid NOT NULL,
  path jsonb NOT NULL CHECK (jsonb_typeof(path)='array' AND jsonb_array_length(path) BETWEEN 1 AND 32),
  next_step_index integer NOT NULL DEFAULT 0 CHECK (next_step_index>=0),
  current_x integer NOT NULL CHECK (current_x>=0),
  current_y integer NOT NULL CHECK (current_y>=0),
  diagonal_steps_used integer NOT NULL DEFAULT 0 CHECK (diagonal_steps_used>=0),
  movement_spent_ft integer NOT NULL DEFAULT 0 CHECK (movement_spent_ft>=0),
  scene_revision bigint NOT NULL CHECK (scene_revision>=0),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','completed','stopped','cancelled','conflict')),
  active_step_index integer,
  result jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,member_id,request_id)
);
CREATE UNIQUE INDEX gm_combat_one_pending_movement_per_encounter_2014
  ON gm_combat.pending_movements_2014(encounter_id)
  WHERE status='pending';

CREATE TABLE gm_combat.opportunity_attack_windows_2014 (
  window_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  movement_id uuid NOT NULL REFERENCES gm_combat.pending_movements_2014(movement_id) ON DELETE RESTRICT,
  step_index integer NOT NULL CHECK (step_index>=0),
  mover_actor_id text NOT NULL,
  attacker_actor_id text NOT NULL,
  from_x integer NOT NULL,
  from_y integer NOT NULL,
  to_x integer NOT NULL,
  to_y integer NOT NULL,
  reach_ft integer NOT NULL CHECK (reach_ft IN (5,10)),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','resolved','passed','skipped')),
  resolution_request_id uuid,
  resolution_digest text,
  decision text CHECK (decision IN ('attack','pass')),
  attack_result jsonb,
  resolved_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(movement_id,step_index,attacker_actor_id)
);

ALTER TABLE gm_combat.pending_movements_2014 OWNER TO postgres;
ALTER TABLE gm_combat.opportunity_attack_windows_2014 OWNER TO postgres;
ALTER TABLE gm_combat.pending_movements_2014 ENABLE ROW LEVEL SECURITY;
ALTER TABLE gm_combat.opportunity_attack_windows_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.pending_movements_2014 FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON TABLE gm_combat.opportunity_attack_windows_2014 FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_scene.combatant_melee_reach_ft_2014(
  p_room_id uuid,p_encounter_id uuid,p_actor_id text
) RETURNS integer
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_state gm_combat.combatant_states%ROWTYPE;
  v_item jsonb;
  v_profile jsonb;
  v_action jsonb;
  v_reach text;
BEGIN
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_actor_id;
  IF NOT FOUND THEN RETURN NULL; END IF;

  IF v_state.actor_type='player' THEN
    FOR v_item IN
      SELECT value FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_state.sheet_snapshot #> '{inventoryState,items}')='array'
          THEN v_state.sheet_snapshot #> '{inventoryState,items}' ELSE '[]'::jsonb END
      )
    LOOP
      IF v_item->>'equippedSlot'='mainHand'
         AND v_item #>> '{snapshot,category}'='weapon'
         AND coalesce(v_item #>> '{snapshot,weaponKindCode}','M')='M'
         AND NOT (coalesce(v_item #> '{snapshot,properties}','[]'::jsonb) ? 'A') THEN
        IF coalesce(v_item #> '{snapshot,properties}','[]'::jsonb) ? 'R'
           OR coalesce(v_item #> '{snapshot,properties}','[]'::jsonb) ? 'reach' THEN
          RETURN 10;
        END IF;
        RETURN 5;
      END IF;
    END LOOP;
    RETURN 5; -- Unarmed strike reach.
  END IF;

  SELECT profile INTO v_profile FROM gm_combat.npc_combat_profiles
   WHERE room_id=p_room_id AND actor_id=p_actor_id
   ORDER BY revision DESC LIMIT 1;
  IF v_profile IS NULL THEN RETURN 5; END IF;

  FOR v_action IN
    SELECT value FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_profile #> '{statBlock,actions}')='array'
        THEN v_profile #> '{statBlock,actions}' ELSE '[]'::jsonb END
    )
  LOOP
    v_reach:=coalesce(v_action->>'reach_ft',v_action->>'reachFeet',v_action->>'reach');
    IF coalesce(v_reach,'') ~ '^[0-9]{1,3}$' AND v_reach::integer>=10 THEN
      RETURN 10;
    END IF;
    IF coalesce(v_action->>'description','') ~* 'reach[[:space:]]+10[[:space:]]+ft'
       OR coalesce(v_action->>'text','') ~* 'reach[[:space:]]+10[[:space:]]+ft' THEN
      RETURN 10;
    END IF;
  END LOOP;
  RETURN 5;
END;
$fn$;
ALTER FUNCTION gm_scene.combatant_melee_reach_ft_2014(uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.combatant_melee_reach_ft_2014(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;

-- A trigger exists only when a hostile, conscious, unblinded creature that still
-- has its reaction leaves the mover's 5/10-foot reach and has clear sight.
CREATE OR REPLACE FUNCTION gm_scene.opportunity_attack_candidates_2014(
  p_room_id uuid,p_encounter_id uuid,p_mover_actor_id text,
  p_from_x integer,p_from_y integer,p_to_x integer,p_to_y integer
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_mover gm_combat.combatant_states%ROWTYPE;
  v_mover_token jsonb;
  v_mover_kind text;
  v_mover_size integer;
  v_mover_token_count integer;
  v_candidate record;
  v_attacker_size integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_reach integer;
  v_before_x integer;
  v_before_y integer;
  v_after_x integer;
  v_after_y integer;
  v_gap_x integer;
  v_gap_y integer;
  v_before_ft integer;
  v_after_ft integer;
  v_result jsonb:='[]'::jsonb;
  v_sight boolean;
BEGIN
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id FOR SHARE;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_OA_SCENE_UNAVAILABLE';
  END IF;

  SELECT * INTO v_mover FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_mover_actor_id;
  IF NOT FOUND OR v_mover.hit_points<=0 THEN RETURN '[]'::jsonb; END IF;
  SELECT count(*) INTO v_mover_token_count
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_mover_actor_id;
  IF v_mover_token_count<>1 THEN
    RAISE EXCEPTION 'S02_OA_MOVER_TOKEN_INVALID';
  END IF;
  SELECT e.value INTO v_mover_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_mover_actor_id;
  IF coalesce(v_mover_token->>'kind','') NOT IN ('pc','ally','enemy') THEN
    RAISE EXCEPTION 'S02_OA_MOVER_TOKEN_INVALID';
  END IF;
  v_mover_kind:=v_mover_token->>'kind';
  v_mover_size:=gm_s02.scene_grid_footprint_cells_2014(v_mover.actor_type,v_mover.sheet_snapshot);
  IF v_mover_size IS NULL THEN RAISE EXCEPTION 'S02_OA_MOVER_SIZE_UNKNOWN'; END IF;
  IF (v_mover.actor_type='player' AND v_mover_kind<>'pc')
     OR (v_mover.actor_type='npc' AND v_mover_kind='pc') THEN
    RAISE EXCEPTION 'S02_OA_MOVER_TOKEN_KIND_MISMATCH';
  END IF;

  FOR v_candidate IN
    SELECT c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot,
           e.value AS token,r.reaction_available
      FROM gm_combat.combatant_states c
      JOIN gm_combat.combatant_reaction_states r
        ON r.room_id=c.room_id AND r.encounter_id=c.encounter_id AND r.actor_id=c.actor_id
      JOIN LATERAL jsonb_array_elements(v_scene.scene_json->'entities') e(value)
        ON e.value->>'actorId'=c.actor_id
     WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
       AND c.actor_id<>p_mover_actor_id
       AND c.hit_points>0 AND r.reaction_available
       AND lower(coalesce(e.value->>'kind','')) IN ('pc','ally','enemy')
       AND (
         (v_mover_kind='enemy' AND lower(e.value->>'kind') IN ('pc','ally'))
         OR (v_mover_kind IN ('pc','ally') AND lower(e.value->>'kind')='enemy')
       )
       AND NOT EXISTS (
         SELECT 1 FROM jsonb_array_elements(coalesce(c.conditions,'[]'::jsonb)) cond(value)
          WHERE lower(coalesce(cond.value->>'condition_id',cond.value->>'conditionId',cond.value #>> '{}'))
            IN ('incapacitated','unconscious','paralyzed','petrified','stunned','blinded')
       )
     ORDER BY c.actor_id
  LOOP
    IF (v_candidate.actor_type='player' AND v_candidate.token->>'kind'<>'pc')
       OR (v_candidate.actor_type='npc' AND v_candidate.token->>'kind'='pc')
       OR coalesce(v_candidate.token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_candidate.token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_candidate.actor_type,v_candidate.sheet_snapshot
    );
    IF v_attacker_size IS NULL THEN CONTINUE; END IF;
    v_attacker_x:=(v_candidate.token->>'x')::integer;
    v_attacker_y:=(v_candidate.token->>'y')::integer;
    v_reach:=gm_scene.combatant_melee_reach_ft_2014(p_room_id,p_encounter_id,v_candidate.actor_id);
    IF v_reach IS NULL THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,p_from_x-(v_attacker_x+v_attacker_size-1),
      v_attacker_x-(p_from_x+v_mover_size-1));
    v_gap_y:=greatest(0,p_from_y-(v_attacker_y+v_attacker_size-1),
      v_attacker_y-(p_from_y+v_mover_size-1));
    v_before_ft:=greatest(v_gap_x,v_gap_y)*5;
    v_gap_x:=greatest(0,p_to_x-(v_attacker_x+v_attacker_size-1),
      v_attacker_x-(p_to_x+v_mover_size-1));
    v_gap_y:=greatest(0,p_to_y-(v_attacker_y+v_attacker_size-1),
      v_attacker_y-(p_to_y+v_mover_size-1));
    v_after_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_before_ft>v_reach OR v_after_ft<=v_reach THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_attacker_x,v_attacker_y,p_from_x,p_from_y
    );
    IF NOT v_sight THEN CONTINUE; END IF;

    v_result:=v_result||jsonb_build_array(jsonb_build_object(
      'attacker_actor_id',v_candidate.actor_id,
      'reach_ft',v_reach,'distance_before_ft',v_before_ft,'distance_after_ft',v_after_ft
    ));
  END LOOP;
  RETURN v_result;
END;
$fn$;
ALTER FUNCTION gm_scene.opportunity_attack_candidates_2014(uuid,uuid,text,integer,integer,integer,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.opportunity_attack_candidates_2014(uuid,uuid,text,integer,integer,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

-- Resume only after every pending reaction at the current exit square was resolved.
CREATE OR REPLACE FUNCTION gm_scene.resume_pending_movement_2014(p_movement_id uuid)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_move gm_combat.pending_movements_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_mover gm_combat.combatant_states%ROWTYPE;
  v_token jsonb;
  v_token_index integer;
  v_token_count integer;
  v_size integer;
  v_x integer;
  v_y integer;
  v_dx integer;
  v_dy integer;
  v_next_x integer;
  v_next_y integer;
  v_diagonal integer;
  v_prior_diagonal integer;
  v_completed_diagonal integer;
  v_step_cost integer;
  v_batch_spent integer:=0;
  v_candidates jsonb;
  v_candidate jsonb;
  v_pending_count integer;
  v_index integer;
  v_point jsonb;
  v_new_scene jsonb;
  v_scene_revision bigint;
  v_encounter_revision bigint;
  v_turn_revision bigint;
  v_event_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
  v_request_digest text;
  v_result jsonb;
  v_now timestamptz:=clock_timestamp();
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:room:'||(SELECT room_id::text FROM gm_combat.pending_movements_2014 WHERE movement_id=p_movement_id),0));
  SELECT * INTO v_move FROM gm_combat.pending_movements_2014
   WHERE movement_id=p_movement_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found'); END IF;
  IF v_move.status<>'pending' THEN
    RETURN coalesce(v_move.result,jsonb_build_object('status',v_move.status,'movement_id',v_move.movement_id))
      ||jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_move.room_id AND encounter_id=v_move.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    UPDATE gm_combat.pending_movements_2014 SET status='cancelled',updated_at=v_now
     WHERE movement_id=p_movement_id;
    RETURN jsonb_build_object('status','cancelled','error_code','S02_OA_ENCOUNTER_NOT_ACTIVE');
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_move.room_id AND encounter_id=v_move.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_turn.turn_id<>v_move.turn_id OR v_turn.actor_id<>v_move.mover_actor_id THEN
    UPDATE gm_combat.pending_movements_2014 SET status='conflict',updated_at=v_now
     WHERE movement_id=p_movement_id;
    RETURN jsonb_build_object('status','conflict','error_code','S02_OA_TURN_CHANGED');
  END IF;
  SELECT * INTO v_mover FROM gm_combat.combatant_states
   WHERE room_id=v_move.room_id AND encounter_id=v_move.encounter_id
     AND actor_id=v_move.mover_actor_id FOR UPDATE;
  IF NOT FOUND OR v_mover.hit_points<=0 OR EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_mover.conditions,'[]'::jsonb)) c(value)
     WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
       IN ('incapacitated','unconscious','paralyzed','petrified','stunned','grappled','restrained')
  ) THEN
    UPDATE gm_combat.pending_movements_2014
       SET status='stopped',result=jsonb_build_object('status','stopped',
         'movement_id',movement_id,'reason','mover_incapacitated',
         'position',jsonb_build_object('x',current_x,'y',current_y)),
         updated_at=v_now
     WHERE movement_id=p_movement_id;
    UPDATE gm_scene.movement_write_receipts
       SET result=(SELECT result FROM gm_combat.pending_movements_2014 WHERE movement_id=p_movement_id)
     WHERE room_id=v_move.room_id AND member_id=v_move.member_id AND request_id=v_move.request_id;
    RETURN (SELECT result FROM gm_combat.pending_movements_2014 WHERE movement_id=p_movement_id);
  END IF;

  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_move.room_id FOR UPDATE;
  IF NOT FOUND OR v_scene.revision<>v_move.scene_revision
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_move.encounter_id::text THEN
    UPDATE gm_combat.pending_movements_2014 SET status='conflict',
      result=jsonb_build_object('status','conflict','error_code','S02_OA_SCENE_CHANGED'),
      updated_at=v_now WHERE movement_id=p_movement_id;
    RETURN (SELECT result FROM gm_combat.pending_movements_2014 WHERE movement_id=p_movement_id);
  END IF;

  IF EXISTS (SELECT 1 FROM gm_combat.opportunity_attack_windows_2014
      WHERE movement_id=p_movement_id AND step_index=v_move.next_step_index AND status='pending') THEN
    RETURN jsonb_build_object('status','reaction_pending','movement_id',p_movement_id,
      'step_index',v_move.next_step_index,'pending_windows',(
        SELECT coalesce(jsonb_agg(jsonb_build_object(
          'window_id',w.window_id,'attacker_actor_id',w.attacker_actor_id,'mover_actor_id',w.mover_actor_id,
          'reach_ft',w.reach_ft),'{}'::jsonb),'[]'::jsonb)
          FROM gm_combat.opportunity_attack_windows_2014 w
         WHERE w.movement_id=p_movement_id AND w.step_index=v_move.next_step_index AND w.status='pending'
      ));
  END IF;

  SELECT count(*),min((ordinality-1)::integer) INTO v_token_count,v_token_index
    FROM jsonb_array_elements(v_scene.scene_json->'entities') WITH ORDINALITY e(value,ordinality)
   WHERE e.value->>'actorId'=v_move.mover_actor_id;
  IF v_token_count<>1 THEN RAISE EXCEPTION 'S02_OA_MOVER_TOKEN_NOT_UNIQUE'; END IF;
  SELECT e.value INTO v_token FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_move.mover_actor_id;
  v_x:=(v_token->>'x')::integer;
  v_y:=(v_token->>'y')::integer;
  IF v_x<>v_move.current_x OR v_y<>v_move.current_y THEN
    RAISE EXCEPTION 'S02_OA_MOVEMENT_POSITION_MISMATCH';
  END IF;
  v_size:=gm_s02.scene_grid_footprint_cells_2014(v_mover.actor_type,v_mover.sheet_snapshot);
  IF v_size IS NULL THEN RAISE EXCEPTION 'S02_OA_MOVER_SIZE_UNKNOWN'; END IF;
  v_diagonal:=v_move.diagonal_steps_used;
  v_completed_diagonal:=v_move.diagonal_steps_used;
  v_index:=v_move.next_step_index;

  FOR v_point IN
    SELECT value FROM jsonb_array_elements(v_move.path) WITH ORDINALITY p(value,ordinality)
     WHERE (p.ordinality-1)>=v_move.next_step_index
     ORDER BY p.ordinality
  LOOP
    IF jsonb_typeof(v_point) IS DISTINCT FROM 'object'
       OR coalesce(v_point->>'x','') !~ '^[0-9]{1,3}$'
       OR coalesce(v_point->>'y','') !~ '^[0-9]{1,3}$' THEN
      RAISE EXCEPTION 'S02_OA_PENDING_PATH_CORRUPT';
    END IF;
    v_next_x:=(v_point->>'x')::integer;
    v_next_y:=(v_point->>'y')::integer;
    v_dx:=v_next_x-v_x;
    v_dy:=v_next_y-v_y;
    v_prior_diagonal:=v_diagonal;
    IF greatest(abs(v_dx),abs(v_dy))<>1
       OR gm_scene.movement_edge_blocked_2014(v_scene.scene_json,v_x,v_y,v_next_x,v_next_y) THEN
      RAISE EXCEPTION 'S02_OA_PENDING_PATH_NO_LONGER_CONTIGUOUS';
    END IF;
    IF v_dx<>0 AND v_dy<>0 THEN
      IF NOT gm_scene.movement_cell_open_2014(v_move.room_id,v_move.encounter_id,
          v_scene.scene_json,v_x+v_dx,v_y,v_size,v_move.mover_actor_id)
         AND NOT gm_scene.movement_cell_open_2014(v_move.room_id,v_move.encounter_id,
          v_scene.scene_json,v_x,v_y+v_dy,v_size,v_move.mover_actor_id) THEN
        RAISE EXCEPTION 'S02_OA_PENDING_DIAGONAL_BLOCKED';
      END IF;
      v_diagonal:=v_diagonal+1;
      v_step_cost:=CASE WHEN v_diagonal%2=0 THEN 10 ELSE 5 END;
    ELSE
      v_step_cost:=5;
    END IF;
    IF NOT gm_scene.movement_cell_open_2014(v_move.room_id,v_move.encounter_id,
       v_scene.scene_json,v_next_x,v_next_y,v_size,v_move.mover_actor_id) THEN
      RAISE EXCEPTION 'S02_OA_PENDING_CELL_BLOCKED';
    END IF;

    IF NOT v_turn.disengage_active THEN
      v_candidates:=gm_scene.opportunity_attack_candidates_2014(
        v_move.room_id,v_move.encounter_id,v_move.mover_actor_id,
        v_x,v_y,v_next_x,v_next_y
      );
      FOR v_candidate IN SELECT value FROM jsonb_array_elements(v_candidates) LOOP
        INSERT INTO gm_combat.opportunity_attack_windows_2014(
          room_id,encounter_id,movement_id,step_index,mover_actor_id,attacker_actor_id,
          from_x,from_y,to_x,to_y,reach_ft,status
        ) VALUES (
          v_move.room_id,v_move.encounter_id,p_movement_id,v_index,v_move.mover_actor_id,
          v_candidate->>'attacker_actor_id',v_x,v_y,v_next_x,v_next_y,
          (v_candidate->>'reach_ft')::integer,'pending'
        ) ON CONFLICT(movement_id,step_index,attacker_actor_id) DO NOTHING;
      END LOOP;
    END IF;

    SELECT count(*) INTO v_pending_count
      FROM gm_combat.opportunity_attack_windows_2014
     WHERE movement_id=p_movement_id AND step_index=v_index AND status='pending';

    IF v_pending_count>0 THEN
      IF v_batch_spent>0 THEN
        v_new_scene:=jsonb_set(
          jsonb_set(v_scene.scene_json,ARRAY['entities',v_token_index::text,'x'],to_jsonb(v_x),true),
          ARRAY['entities',v_token_index::text,'y'],to_jsonb(v_y),true
        );
        v_scene_revision:=v_scene.revision+1;
        UPDATE gm_scene.room_scenes
           SET revision=v_scene_revision,scene_json=v_new_scene,
               scene_digest=encode(sha256(convert_to(v_new_scene::text,'UTF8')),'hex'),
               updated_by=v_move.member_id,updated_at=v_now
         WHERE room_id=v_move.room_id;
        INSERT INTO gm_scene.scene_revision_events(room_id,revision,request_id,member_id,scene_digest)
        VALUES(v_move.room_id,v_scene_revision,v_move.request_id,v_move.member_id,
          encode(sha256(convert_to(v_new_scene::text,'UTF8')),'hex'));
        UPDATE gm_combat.turn_economy
           SET movement_remaining_ft=movement_remaining_ft-v_batch_spent,
               diagonal_steps_used=v_completed_diagonal,
               revision=revision+1,updated_at=v_now
         WHERE encounter_id=v_move.encounter_id AND room_id=v_move.room_id
         RETURNING revision INTO v_turn_revision;
      ELSE
        v_scene_revision:=v_scene.revision;
        v_turn_revision:=v_turn.revision;
      END IF;
      v_encounter_revision:=v_encounter.revision+1;
      UPDATE gm_combat.encounters SET revision=v_encounter_revision,updated_at=v_now
       WHERE room_id=v_move.room_id AND encounter_id=v_move.encounter_id;
      UPDATE gm_combat.pending_movements_2014
         SET current_x=v_x,current_y=v_y,next_step_index=v_index,
             scene_revision=v_scene_revision,active_step_index=v_index,
             diagonal_steps_used=v_completed_diagonal,
             movement_spent_ft=movement_spent_ft+v_batch_spent,
             result=jsonb_build_object('status','reaction_pending','movement_id',p_movement_id,
               'mover_actor_id',v_move.mover_actor_id,'step_index',v_index,
               'position',jsonb_build_object('x',v_x,'y',v_y),
               'to',jsonb_build_object('x',v_next_x,'y',v_next_y),
               'movement_spent_ft',v_move.movement_spent_ft+v_batch_spent,
               'movement_remaining_ft',v_turn.movement_remaining_ft-v_batch_spent,
               'scene_revision',v_scene_revision,'turn_revision',v_turn_revision,
               'encounter_revision',v_encounter_revision,
               'pending_windows',(SELECT coalesce(jsonb_agg(jsonb_build_object(
                 'window_id',w.window_id,'attacker_actor_id',w.attacker_actor_id,
                 'reach_ft',w.reach_ft),'{}'::jsonb),'[]'::jsonb)
                 FROM gm_combat.opportunity_attack_windows_2014 w
                WHERE w.movement_id=p_movement_id AND w.step_index=v_index AND w.status='pending')),
             updated_at=v_now
       WHERE movement_id=p_movement_id;
      v_result:=(SELECT result FROM gm_combat.pending_movements_2014 WHERE movement_id=p_movement_id);
      UPDATE gm_scene.movement_write_receipts SET result=v_result
       WHERE room_id=v_move.room_id AND member_id=v_move.member_id AND request_id=v_move.request_id;
      INSERT INTO gm_combat.domain_events(
        event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
        aggregate_revision,sequence_no,event_type,payload,visibility
      ) VALUES (
        v_event_id,v_operation_id,v_command_id,v_move.encounter_id,
        v_encounter.world_id,v_encounter.campaign_id,v_move.room_id,
        v_encounter_revision,1,'combat.opportunity_attack_window.opened',v_result,'room'
      );
      INSERT INTO gm_combat.transactional_outbox(
        event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
      ) VALUES (
        v_event_id,v_move.encounter_id,v_encounter.world_id,v_encounter.campaign_id,
        v_move.room_id,v_encounter_revision,'combat.opportunity_attack_window.opened',
        jsonb_build_object('event_id',v_event_id,'encounter_id',v_move.encounter_id,
          'aggregate_revision',v_encounter_revision,'event_type','combat.opportunity_attack_window.opened',
          'window',v_result),'pending'
      );
      RETURN v_result;
    END IF;

    v_batch_spent:=v_batch_spent+v_step_cost;
    v_x:=v_next_x;
    v_y:=v_next_y;
    v_completed_diagonal:=v_diagonal;
    v_index:=v_index+1;
  END LOOP;

  IF v_batch_spent>0 THEN
    v_new_scene:=jsonb_set(
      jsonb_set(v_scene.scene_json,ARRAY['entities',v_token_index::text,'x'],to_jsonb(v_x),true),
      ARRAY['entities',v_token_index::text,'y'],to_jsonb(v_y),true
    );
    v_scene_revision:=v_scene.revision+1;
    UPDATE gm_scene.room_scenes
       SET revision=v_scene_revision,scene_json=v_new_scene,
           scene_digest=encode(sha256(convert_to(v_new_scene::text,'UTF8')),'hex'),
           updated_by=v_move.member_id,updated_at=v_now
     WHERE room_id=v_move.room_id;
    INSERT INTO gm_scene.scene_revision_events(room_id,revision,request_id,member_id,scene_digest)
    VALUES(v_move.room_id,v_scene_revision,v_move.request_id,v_move.member_id,
      encode(sha256(convert_to(v_new_scene::text,'UTF8')),'hex'));
    UPDATE gm_combat.turn_economy
       SET movement_remaining_ft=movement_remaining_ft-v_batch_spent,
           diagonal_steps_used=v_completed_diagonal,revision=revision+1,updated_at=v_now
     WHERE encounter_id=v_move.encounter_id AND room_id=v_move.room_id
     RETURNING revision INTO v_turn_revision;
  ELSE
    v_scene_revision:=v_scene.revision;
    v_turn_revision:=v_turn.revision;
  END IF;

  IF v_batch_spent>0 OR v_index>=jsonb_array_length(v_move.path) THEN
    v_encounter_revision:=v_encounter.revision+1;
    UPDATE gm_combat.encounters SET revision=v_encounter_revision,updated_at=v_now
     WHERE room_id=v_move.room_id AND encounter_id=v_move.encounter_id;
  ELSE
    v_encounter_revision:=v_encounter.revision;
  END IF;

  v_result:=jsonb_build_object('status','committed','movement_id',p_movement_id,
    'actor_id',v_move.mover_actor_id,
    'from',jsonb_build_object('x',v_move.current_x,'y',v_move.current_y),
    'to',jsonb_build_object('x',v_x,'y',v_y),
    'movement_spent_ft',v_move.movement_spent_ft+v_batch_spent,
    'movement_remaining_ft',v_turn.movement_remaining_ft-v_batch_spent,
    'scene_revision',v_scene_revision,'turn_revision',v_turn_revision,
    'encounter_revision',v_encounter_revision,'idempotent_replay',false);
  UPDATE gm_combat.pending_movements_2014
     SET current_x=v_x,current_y=v_y,next_step_index=v_index,
         diagonal_steps_used=v_completed_diagonal,movement_spent_ft=movement_spent_ft+v_batch_spent,
         status='completed',result=v_result,updated_at=v_now
   WHERE movement_id=p_movement_id;
  UPDATE gm_scene.movement_write_receipts SET result=v_result
   WHERE room_id=v_move.room_id AND member_id=v_move.member_id AND request_id=v_move.request_id;
  IF v_batch_spent>0 THEN
    v_event_id:=gen_random_uuid();
    INSERT INTO gm_combat.domain_events(
      event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
      aggregate_revision,sequence_no,event_type,payload,visibility
    ) VALUES (
      v_event_id,gen_random_uuid(),gen_random_uuid(),v_move.encounter_id,
      v_encounter.world_id,v_encounter.campaign_id,v_move.room_id,
      v_encounter_revision,1,'combatant.moved',v_result,'room'
    );
    INSERT INTO gm_combat.transactional_outbox(
      event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
    ) VALUES (
      v_event_id,v_move.encounter_id,v_encounter.world_id,v_encounter.campaign_id,
      v_move.room_id,v_encounter_revision,'combatant.moved',
      jsonb_build_object('event_id',v_event_id,'encounter_id',v_move.encounter_id,
        'aggregate_revision',v_encounter_revision,'event_type','combatant.moved','movement',v_result),
      'pending'
    );
  END IF;
  RETURN v_result;
END;
$fn$;
ALTER FUNCTION gm_scene.resume_pending_movement_2014(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.resume_pending_movement_2014(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_scene.begin_pending_movement_2014(
  p_room_id uuid,p_member_id uuid,p_encounter_id uuid,p_request_id uuid,p_request_digest text,
  p_mover_actor_id text,p_turn_id uuid,p_path jsonb,p_start_x integer,p_start_y integer,
  p_diagonal_steps integer,p_scene_revision bigint
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat
AS $fn$
DECLARE
  v_movement_id uuid;
  v_result jsonb;
BEGIN
  IF EXISTS (SELECT 1 FROM gm_combat.pending_movements_2014
      WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND status='pending') THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_OA_PENDING_MOVEMENT_EXISTS');
  END IF;
  INSERT INTO gm_combat.pending_movements_2014(
    room_id,encounter_id,mover_actor_id,member_id,request_id,request_digest,turn_id,
    path,next_step_index,current_x,current_y,diagonal_steps_used,scene_revision
  ) VALUES (
    p_room_id,p_encounter_id,p_mover_actor_id,p_member_id,p_request_id,p_request_digest,p_turn_id,
    p_path,0,p_start_x,p_start_y,p_diagonal_steps,p_scene_revision
  ) RETURNING movement_id INTO v_movement_id;
  v_result:=gm_scene.resume_pending_movement_2014(v_movement_id);
  INSERT INTO gm_scene.movement_write_receipts(room_id,member_id,request_id,request_digest,result)
  VALUES(p_room_id,p_member_id,p_request_id,p_request_digest,v_result)
  ON CONFLICT(room_id,member_id,request_id) DO UPDATE SET result=EXCLUDED.result;
  RETURN v_result;
END;
$fn$;
ALTER FUNCTION gm_scene.begin_pending_movement_2014(uuid,uuid,uuid,uuid,text,text,uuid,jsonb,integer,integer,integer,bigint) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.begin_pending_movement_2014(uuid,uuid,uuid,uuid,text,text,uuid,jsonb,integer,integer,integer,bigint)
  FROM PUBLIC,anon,authenticated,service_role;

-- Player movement routes now pause at the first valid opportunity-attack window.
DO $patch_move_rpc$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_move_combatant_v1(text,text,uuid,bigint,bigint,bigint,jsonb)'::regprocedure
  ),E'\r','');
  v_old:=E'  v_scene_json:=jsonb_set(\n'
    ||E'    jsonb_set(v_scene.scene_json,ARRAY[''entities'',v_token_index::text,''x''],to_jsonb(v_x),true),\n'
    ||E'    ARRAY[''entities'',v_token_index::text,''y''],to_jsonb(v_y),true\n'
    ||E'  );\n';
  v_new:=E'  v_result:=gm_scene.begin_pending_movement_2014(\n'
    ||E'    v_room.id,v_member,v_encounter.encounter_id,p_request_id,v_request_digest,\n'
    ||E'    v_member::text,v_turn.turn_id,p_path,\n'
    ||E'    (v_token->>''x'')::integer,(v_token->>''y'')::integer,\n'
    ||E'    v_turn.diagonal_steps_used,v_scene.revision\n'
    ||E'  );\n'
    ||E'  RETURN v_result;\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_OA_MOVE_RPC_PATCH_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_move_rpc$;

-- A pending opportunity window must be resolved before the GM advances initiative.
DO $patch_advance_turn$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.gm_v5_advance_turn_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text)'::regprocedure
  ),E'\r','');
  v_old:=E'  SELECT * INTO v_encounter FROM gm_combat.encounters\n'
    ||E'   WHERE encounter_id=p_encounter_id AND room_id=p_room_id\n'
    ||E'     AND world_id=p_world_id AND campaign_id=p_campaign_id\n'
    ||E'   FOR UPDATE;\n';
  v_new:=v_old
    ||E'  IF EXISTS (SELECT 1 FROM gm_combat.pending_movements_2014\n'
    ||E'      WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND status=''pending'') THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_TURN_ADVANCE_OPPORTUNITY_WINDOW_PENDING'');\n'
    ||E'  END IF;\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_OA_ADVANCE_TURN_PATCH_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=E'         cunning_action_used=false,dash_movement_ft=0,diagonal_steps_used=0,\n'
    ||E'         revision=revision+1,updated_at=v_now\n';
  v_new:=E'         cunning_action_used=false,dash_movement_ft=0,diagonal_steps_used=0,\n'
    ||E'         disengage_active=false,revision=revision+1,updated_at=v_now\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_OA_ADVANCE_TURN_RESET_PATCH_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_advance_turn$;

-- Make Rogue Cunning Action: Disengage spend the bonus action and suppress OA triggers.
DO $patch_cunning_disengage$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_rogue_cunning_action_v1(text,text,uuid,bigint,bigint,text)'::regprocedure
  ),E'\r','');
  v_old:=E'  IF p_option=''disengage'' THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''unavailable'',\n'
    ||E'      ''error_code'',''S02_CUNNING_ACTION_DISENGAGE_REQUIRES_OPPORTUNITY_ATTACK_OWNER'');\n'
    ||E'  ELSIF p_option=''hide'' THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''unavailable'',\n'
    ||E'      ''error_code'',''S02_CUNNING_ACTION_HIDE_REQUIRES_LINE_OF_SIGHT_AND_STEALTH_OWNER'');\n'
    ||E'  END IF;\n';
  v_new:=E'  IF p_option=''hide'' THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''unavailable'',\n'
    ||E'      ''error_code'',''S02_CUNNING_ACTION_HIDE_REQUIRES_LINE_OF_SIGHT_AND_STEALTH_OWNER'');\n'
    ||E'  END IF;\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_OA_CUNNING_DISENGAGE_PATCH_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_bonus_ft:=v_state.movement_speed_ft;\n';
  v_new:=E'  v_bonus_ft:=CASE WHEN p_option=''dash'' THEN v_state.movement_speed_ft ELSE 0 END;\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_OA_CUNNING_DASH_BONUS_PATCH_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'     SET bonus_action_used=true,cunning_action_used=true,\n'
    ||E'         dash_movement_ft=dash_movement_ft+v_bonus_ft,\n'
    ||E'         movement_remaining_ft=movement_remaining_ft+v_bonus_ft,\n';
  v_new:=E'     SET bonus_action_used=true,cunning_action_used=true,\n'
    ||E'         disengage_active=(p_option=''disengage''),\n'
    ||E'         dash_movement_ft=dash_movement_ft+v_bonus_ft,\n'
    ||E'         movement_remaining_ft=movement_remaining_ft+v_bonus_ft,\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_OA_CUNNING_DISENGAGE_FLAG_PATCH_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_definition:=replace(v_definition,E'''option'',''dash''',E'''option'',p_option');
  v_definition:=replace(v_definition,E'''dash_movement_ft'',v_bonus_ft,E'''dash_movement_ft'',v_bonus_ft,'
    ||E'''disengage_active'',p_option=''disengage''');
  v_definition:=replace(v_definition,E'''rogue.cunning_action.dash''',
    E'CASE WHEN p_option=''disengage'' THEN ''rogue.cunning_action.disengage'' ELSE ''rogue.cunning_action.dash'' END');
  EXECUTE v_definition;
END;
$patch_cunning_disengage$;

-- Expose the player's own Disengage flag in the authenticated turn-state read model.
DO $patch_player_disengage_read$
DECLARE
  v_definition text;
  v_old text:=E'''cunning_action_used'',v_turn.cunning_action_used,';
  v_new text:=E'''cunning_action_used'',v_turn.cunning_action_used,\n'
    ||E'    ''disengage_active'',v_turn.disengage_active,';
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_get_player_turn_state_v1(text,text)'::regprocedure
  ),E'\r','');
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_OA_PLAYER_DISENGAGE_READ_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_player_disengage_read$;

-- GM/service-role read model for a reconnecting GM.
CREATE OR REPLACE FUNCTION public.gm_v5_get_pending_opportunity_attacks_v1(
  p_room_id uuid,p_encounter_id uuid,p_gm_user_id uuid
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_combat
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_movement jsonb;
  v_windows jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_OA_READ_SERVICE_REQUIRED';
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id;
  IF NOT FOUND OR v_encounter.created_by<>p_gm_user_id OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','not_found');
  END IF;
  SELECT jsonb_build_object(
    'movement_id',m.movement_id,'mover_actor_id',m.mover_actor_id,
    'current_position',jsonb_build_object('x',m.current_x,'y',m.current_y),
    'next_step_index',m.next_step_index,'movement_spent_ft',m.movement_spent_ft,
    'path_length',jsonb_array_length(m.path),'status',m.status
  ) INTO v_movement
    FROM gm_combat.pending_movements_2014 m
   WHERE m.room_id=p_room_id AND m.encounter_id=p_encounter_id AND m.status='pending'
   ORDER BY m.created_at LIMIT 1;
  IF v_movement IS NULL THEN
    RETURN jsonb_build_object('status','none','encounter_id',p_encounter_id,
      'encounter_revision',v_encounter.revision);
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'window_id',w.window_id,'movement_id',w.movement_id,'step_index',w.step_index,
    'attacker_actor_id',w.attacker_actor_id,'mover_actor_id',w.mover_actor_id,
    'reach_ft',w.reach_ft,'from',jsonb_build_object('x',w.from_x,'y',w.from_y),
    'to',jsonb_build_object('x',w.to_x,'y',w.to_y),'status',w.status
  ) ORDER BY w.created_at,w.attacker_actor_id),'[]'::jsonb)
    INTO v_windows
    FROM gm_combat.opportunity_attack_windows_2014 w
   WHERE w.movement_id=(v_movement->>'movement_id')::uuid
     AND w.status='pending';
  RETURN jsonb_build_object('status','pending','encounter_id',p_encounter_id,
    'encounter_revision',v_encounter.revision,'movement',v_movement,'windows',v_windows);
END;
$fn$;
ALTER FUNCTION public.gm_v5_get_pending_opportunity_attacks_v1(uuid,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_pending_opportunity_attacks_v1(uuid,uuid,uuid)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_pending_opportunity_attacks_v1(uuid,uuid,uuid) TO service_role;

-- The attack is rolled from the GM-approved PC sheet or NPC combat profile.
-- The client supplies only the decision and pending window identity.
CREATE OR REPLACE FUNCTION public.gm_v5_resolve_opportunity_attack_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_gm_user_id uuid,p_window_id uuid,p_decision text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_scene,gm_s02
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.opportunity_attack_windows_2014%ROWTYPE;
  v_move gm_combat.pending_movements_2014%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_profile jsonb;
  v_item jsonb;
  v_snapshot jsonb;
  v_inventory jsonb;
  v_properties jsonb;
  v_action jsonb;
  v_weapon_name text;
  v_weapon_category text;
  v_weapon_proficient boolean:=false;
  v_class text;
  v_ability text:='str';
  v_ability_score integer;
  v_ability_mod integer;
  v_proficiency integer;
  v_attack_bonus integer;
  v_target_ac integer;
  v_natural integer;
  v_critical boolean;
  v_hit boolean;
  v_dice_count integer:=0;
  v_dice_sides integer:=0;
  v_damage_flat integer:=0;
  v_damage_dice integer:=0;
  v_damage_total integer:=0;
  v_damage_type text:='bludgeoning';
  v_damage_magical boolean:=false;
  v_formula text;
  v_match text[];
  v_rolls jsonb:='[]'::jsonb;
  v_dice_i integer;
  v_result jsonb;
  v_effect_result jsonb;
  v_command_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_request_id uuid:=gen_random_uuid();
  v_digest text;
  v_key text;
  v_next jsonb;
  v_state gm_combat.combatant_reaction_states%ROWTYPE;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_OA_RESOLVE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_gm_user_id IS NULL OR p_window_id IS NULL
     OR p_decision IS NULL OR p_decision NOT IN ('attack','pass') THEN
    RAISE EXCEPTION 'V5_OA_RESOLVE_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND world_id=p_world_id AND campaign_id=p_campaign_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' OR v_encounter.created_by<>p_gm_user_id THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_OA_ENCOUNTER_OR_GM_INVALID');
  END IF;

  SELECT * INTO v_window FROM gm_combat.opportunity_attack_windows_2014
   WHERE window_id=p_window_id AND room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found','error_code','V5_OA_WINDOW_NOT_FOUND'); END IF;
  IF v_window.status<>'pending' THEN
    IF v_window.decision=p_decision THEN
      RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,
        'decision',v_window.decision,'attack_result',v_window.attack_result,
        'encounter_revision',v_encounter.revision);
    END IF;
    RETURN jsonb_build_object('status','conflict','error_code','V5_OA_WINDOW_ALREADY_RESOLVED');
  END IF;
  IF v_encounter.revision<>p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_OA_ENCOUNTER_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_move FROM gm_combat.pending_movements_2014
   WHERE movement_id=v_window.movement_id AND status='pending' FOR UPDATE;
  IF NOT FOUND OR v_move.encounter_id<>p_encounter_id
     OR v_move.next_step_index<>v_window.step_index THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_OA_MOVEMENT_NOT_PENDING');
  END IF;

  SELECT * INTO v_state FROM gm_combat.combatant_reaction_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=v_window.attacker_actor_id FOR UPDATE;
  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=v_window.attacker_actor_id FOR UPDATE;
  IF NOT FOUND OR v_attacker.hit_points<=0 THEN
    UPDATE gm_combat.opportunity_attack_windows_2014
       SET status='skipped',decision=p_decision,resolved_at=clock_timestamp()
     WHERE window_id=p_window_id;
    v_next:=gm_scene.resume_pending_movement_2014(v_move.movement_id);
    RETURN jsonb_build_object('status','skipped','reason','attacker_unavailable','continuation',v_next);
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=v_window.mover_actor_id FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    UPDATE gm_combat.opportunity_attack_windows_2014
       SET status='skipped',decision=p_decision,resolved_at=clock_timestamp()
     WHERE window_id=p_window_id;
    v_next:=gm_scene.resume_pending_movement_2014(v_move.movement_id);
    RETURN jsonb_build_object('status','skipped','reason','mover_unavailable','continuation',v_next);
  END IF;

  IF p_decision='attack' THEN
    IF v_state.actor_id IS NULL OR NOT v_state.reaction_available
       OR v_attacker.hit_points<=0 OR EXISTS (
        SELECT 1 FROM jsonb_array_elements(coalesce(v_attacker.conditions,'[]'::jsonb)) c(value)
         WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
           IN ('incapacitated','unconscious','paralyzed','petrified','stunned','blinded')
       ) THEN
      UPDATE gm_combat.opportunity_attack_windows_2014
         SET status='skipped',decision='attack',resolved_at=clock_timestamp()
       WHERE window_id=p_window_id;
      v_next:=gm_scene.resume_pending_movement_2014(v_move.movement_id);
      RETURN jsonb_build_object('status','skipped','reason','reaction_not_available','continuation',v_next);
    END IF;

    IF v_attacker.actor_type='player' THEN
      v_inventory:=coalesce(v_attacker.sheet_snapshot #> '{inventoryState,items}','[]'::jsonb);
      SELECT value INTO v_item FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_inventory)='array' THEN v_inventory ELSE '[]'::jsonb END
      ) WHERE value->>'equippedSlot'='mainHand'
          AND coalesce(value->>'quantity','1') ~ '^[0-9]+
          v_ability:=CASE
            WHEN coalesce((v_attacker.ability_scores->>'dex')::integer,10)
               > coalesce((v_attacker.ability_scores->>'str')::integer,10) THEN 'dex'
            ELSE 'str' END;
        END IF;
        v_formula:=coalesce(v_snapshot->>'damage','');
        v_damage_type:=lower(coalesce(v_snapshot->>'damageType','bludgeoning'));
        v_damage_type:=CASE v_damage_type
          WHEN 's' THEN 'slashing' WHEN 'kesici' THEN 'slashing'
          WHEN 'p' THEN 'piercing' WHEN 'delici' THEN 'piercing'
          WHEN 'b' THEN 'bludgeoning' WHEN 'ezici' THEN 'bludgeoning'
          ELSE v_damage_type END;
        v_damage_magical:=coalesce((v_snapshot->>'magical')::boolean,false);
        IF coalesce(v_item->>'attuned','false')='true'
           OR coalesce(v_item->>'magical','false')='true' THEN
          v_damage_magical:=true;
        END IF;
        v_weapon_proficient:=EXISTS (
          SELECT 1 FROM jsonb_array_elements_text(
            CASE WHEN jsonb_typeof(v_attacker.sheet_snapshot->'weaponProficiencies')='array'
              THEN v_attacker.sheet_snapshot->'weaponProficiencies' ELSE '[]'::jsonb END
          ) p(value)
           WHERE lower(p.value) IN ('all','tüm silahlar','tum silahlar')
              OR lower(p.value) LIKE '%'||lower(v_weapon_name)||'%'
              OR lower(p.value) LIKE '%'||lower(coalesce(v_snapshot->>'weaponSourceName',''))||'%'
        ) OR EXISTS (
          SELECT 1 FROM jsonb_array_elements_text(
            CASE WHEN jsonb_typeof(v_attacker.sheet_snapshot->'classWeaponProficiencies')='array'
              THEN v_attacker.sheet_snapshot->'classWeaponProficiencies' ELSE '[]'::jsonb END
          ) p(value)
           WHERE lower(p.value) IN ('all','tüm silahlar','tum silahlar')
              OR lower(p.value) LIKE '%'||lower(v_weapon_name)||'%'
              OR lower(p.value) LIKE '%'||lower(coalesce(v_snapshot->>'weaponSourceName',''))||'%'
        );
        IF NOT v_weapon_proficient THEN
          v_weapon_proficient:=CASE
            WHEN v_class IN ('fighter','savaşçı','savasci','barbarian','barbar','paladin','ranger','korucu')
              THEN v_weapon_category IN ('basit','simple','askeri','martial')
            WHEN v_class IN ('bard','ozan','büyücü ozan')
              THEN v_weapon_category IN ('basit','simple')
                OR lower(v_weapon_name) IN ('el arbaleti','hand crossbow','uzun kılıç','longsword','rapier','kısa kılıç','shortsword')
            WHEN v_class IN ('cleric','rahip') THEN v_weapon_category IN ('basit','simple')
            WHEN v_class='druid'
              THEN lower(v_weapon_name) IN ('sopa','club','hançer','dagger','dart','javelin','topuz','mace','asa','quarterstaff','scimitar','sickle','sling','mızrak','spear')
            WHEN v_class IN ('monk','keşiş','kesiş')
              THEN (v_weapon_category IN ('basit','simple') AND coalesce(v_snapshot->>'weaponKindCode','')<>'R')
                OR lower(v_weapon_name) IN ('kısa kılıç','shortsword')
            WHEN v_class IN ('rogue','haydut')
              THEN v_weapon_category IN ('basit','simple')
                OR lower(v_weapon_name) IN ('el arbaleti','hand crossbow','uzun kılıç','longsword','rapier','kısa kılıç','shortsword')
            WHEN v_class IN ('sorcerer','büyücü','warlock','wizard')
              THEN lower(v_weapon_name) IN ('hançer','dagger','dart','sapan','sling','asa','quarterstaff','hafif arbalet','light crossbow')
            ELSE false
          END;
        END IF;
      END IF;
    ELSE
      SELECT profile INTO v_profile FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_attacker.actor_id
       ORDER BY revision DESC LIMIT 1;
      v_action:=NULL;
      IF v_profile IS NOT NULL THEN
        SELECT value INTO v_action FROM jsonb_array_elements(
          CASE WHEN jsonb_typeof(v_profile #> '{statBlock,actions}')='array'
            THEN v_profile #> '{statBlock,actions}' ELSE '[]'::jsonb END
        ) AS a(value)
        WHERE coalesce(value->>'attackType',value->>'attack_type',value->>'type','') ILIKE '%melee%'
           OR coalesce(value->>'description',value->>'text','') ILIKE '%Melee Weapon Attack%'
        LIMIT 1;
      END IF;
      IF v_action IS NOT NULL THEN
        v_formula:=coalesce(v_action->>'damage',v_action->>'damageDice',v_action->>'damage_dice','');
        v_damage_type:=lower(coalesce(v_action->>'damageType',v_action->>'damage_type','bludgeoning'));
        v_attack_bonus:=coalesce(nullif(v_action->>'attackBonus','')::integer,
          nullif(v_action->>'attack_bonus','')::integer,0);
        v_damage_flat:=coalesce(nullif(v_action->>'damageBonus','')::integer,
          nullif(v_action->>'damage_bonus','')::integer,0);
        v_damage_magical:=coalesce((v_action->>'magical')::boolean,false);
      END IF;
    END IF;

    v_ability_score:=coalesce((v_attacker.ability_scores->>v_ability)::integer,10);
    v_ability_mod:=floor((v_ability_score-10)::numeric/2)::integer;
    IF v_attacker.actor_type='player' THEN
      v_proficiency:=coalesce(
        nullif(v_attacker.sheet_snapshot->>'proficiencyBonus','')::integer,
        2+floor((greatest(1,coalesce(nullif(v_attacker.sheet_snapshot->>'level','')::integer,1))-1)/4)::integer
      );
      v_attack_bonus:=v_ability_mod+CASE WHEN v_snapshot IS NULL OR v_weapon_proficient THEN v_proficiency ELSE 0 END;
      IF v_formula IS NOT NULL AND v_formula<>'' THEN
        v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d([1-9][0-9]*)(?:[[:space:]]*\+[[:space:]]*([0-9]+))?$');
        IF v_match IS NOT NULL THEN
          v_dice_count:=v_match[1]::integer;
          v_dice_sides:=v_match[2]::integer;
          v_damage_flat:=v_ability_mod+coalesce(v_match[3]::integer,0);
        ELSE
          v_formula:='';
        END IF;
      END IF;
      IF v_formula IS NULL OR v_formula='' THEN
        -- The unarmed strike is always a legal melee attack and uses 1 + STR modifier.
        v_ability:='str';
        v_ability_score:=coalesce((v_attacker.ability_scores->>'str')::integer,10);
        v_ability_mod:=floor((v_ability_score-10)::numeric/2)::integer;
        v_attack_bonus:=v_ability_mod+v_proficiency;
        v_damage_flat:=1+v_ability_mod;
        v_damage_type:='bludgeoning';
        v_dice_count:=0;
        v_dice_sides:=0;
      END IF;
    ELSE
      IF v_action IS NULL OR coalesce(v_action->>'attackBonus',v_action->>'attack_bonus','')='' THEN
        v_proficiency:=coalesce(
          nullif(v_profile #>> '{statBlock,proficiencyBonus}','')::integer,2
        );
        v_attack_bonus:=v_ability_mod+v_proficiency;
      END IF;
      IF coalesce(v_formula,'')<>'' THEN
        v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d([0-9]+)(?:[[:space:]]*\+[[:space:]]*([0-9]+))?$');
        IF v_match IS NOT NULL THEN
          v_dice_count:=v_match[1]::integer;
          v_dice_sides:=v_match[2]::integer;
          v_damage_flat:=coalesce(nullif(v_action->>'damageBonus','')::integer,0)
            +coalesce(v_match[3]::integer,0);
        ELSE
          v_formula:='';
        END IF;
      END IF;
      IF coalesce(v_formula,'')='' THEN
        v_damage_flat:=1+v_ability_mod;
        v_damage_type:='bludgeoning';
        v_dice_count:=0;v_dice_sides:=0;
      END IF;
    END IF;

    IF v_damage_type NOT IN ('acid','bludgeoning','cold','fire','force','lightning',
      'necrotic','piercing','poison','psychic','radiant','slashing','thunder') THEN
      RAISE EXCEPTION 'V5_OA_DAMAGE_TYPE_INVALID';
    END IF;

    v_natural:=1+floor(random()*20)::integer;
    v_critical:=v_natural=20;
    v_target_ac:=v_target.armor_class;
    v_hit:=v_natural=20 OR (v_natural<>1 AND v_natural+v_attack_bonus>=v_target_ac);
    IF v_hit AND v_dice_count>0 THEN
      FOR v_dice_i IN 1..v_dice_count*CASE WHEN v_critical THEN 2 ELSE 1 END LOOP
        v_damage_dice:=v_damage_dice+(1+floor(random()*v_dice_sides)::integer);
      END LOOP;
    END IF;
    v_damage_total:=CASE WHEN v_hit THEN greatest(0,v_damage_dice+v_damage_flat) ELSE 0 END;
    v_result:=jsonb_build_object(
      'attack_type','opportunity_attack','attacker_actor_id',v_attacker.actor_id,
      'target_actor_id',v_target.actor_id,'weapon_name',coalesce(v_snapshot->>'name','Unarmed Strike'),
      'ability',v_ability,'natural',v_natural,'attack_bonus',v_attack_bonus,
      'total',v_natural+v_attack_bonus,'target_ac',v_target_ac,'hit',v_hit,
      'critical',v_critical,'damage_dice_total',v_damage_dice,
      'damage_flat',v_damage_flat,'damage_total',v_damage_total,
      'damage_type',v_damage_type,'magical',v_damage_magical
    );

    v_key:='opportunity-attack:'||p_window_id::text;
    v_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
      'window_id',p_window_id,'decision','attack','attacker_actor_id',v_attacker.actor_id,
      'target_actor_id',v_target.actor_id,'attack_result',v_result
    )::text,'UTF8')),'hex');
    v_effect_result:=public.gm_v5_apply_combat_effects_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,v_encounter.revision,p_gm_user_id,
      v_command_id,v_operation_id,v_request_id,v_key,v_digest,
      jsonb_build_array(jsonb_build_object(
        'type','damage','target_actor_id',v_target.actor_id,'source_actor_id',v_attacker.actor_id,
        'amount',v_damage_total,'damage_type',v_damage_type,
        'magical',v_damage_magical,'critical',v_critical AND v_hit
      ))
    );
    IF v_effect_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_effect_result;
    END IF;
    UPDATE gm_combat.combatant_reaction_states
       SET reaction_available=false,last_spent_at=clock_timestamp(),
           revision=revision+1,updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id
       AND actor_id=v_attacker.actor_id AND reaction_available;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'V5_OA_REACTION_ATOMIC_SPEND_FAILED';
    END IF;
    UPDATE gm_combat.opportunity_attack_windows_2014
       SET status='resolved',decision='attack',attack_result=v_result,
           resolution_request_id=v_request_id,resolution_digest=v_digest,
           resolved_at=clock_timestamp()
     WHERE window_id=p_window_id;
  ELSE
    v_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
      'window_id',p_window_id,'decision','pass'
    )::text,'UTF8')),'hex');
    UPDATE gm_combat.opportunity_attack_windows_2014
       SET status='passed',decision='pass',resolution_request_id=v_request_id,
           resolution_digest=v_digest,resolved_at=clock_timestamp()
     WHERE window_id=p_window_id;
    UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;
  END IF;

  SELECT count(*) INTO v_pending_count FROM gm_combat.opportunity_attack_windows_2014
   WHERE movement_id=v_move.movement_id AND step_index=v_window.step_index AND status='pending';
  IF v_pending_count>0 THEN
    RETURN jsonb_build_object('status','reaction_pending','movement_id',v_move.movement_id,
      'window_resolved',p_window_id,'decision',p_decision,'attack_result',v_result,
      'pending_windows',(SELECT coalesce(jsonb_agg(jsonb_build_object(
        'window_id',w.window_id,'attacker_actor_id',w.attacker_actor_id,
        'mover_actor_id',w.mover_actor_id),'[]'::jsonb)
        FROM gm_combat.opportunity_attack_windows_2014 w
       WHERE w.movement_id=v_move.movement_id AND w.step_index=v_window.step_index AND w.status='pending'));
  END IF;

  v_next:=gm_scene.resume_pending_movement_2014(v_move.movement_id);
  RETURN jsonb_build_object('status',v_next->>'status','window_resolved',p_window_id,
    'decision',p_decision,'attack_result',v_result,'continuation',v_next);
END;
$fn$;
ALTER FUNCTION public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)
  TO service_role;

COMMIT;

          AND (value->>'quantity')::integer>0
          AND value #>> '{snapshot,category}'='weapon'
          AND coalesce(value #>> '{snapshot,weaponKindCode}','M')='M'
          AND NOT (coalesce(value #> '{snapshot,properties}','[]'::jsonb) ? 'A')
      LIMIT 1;
      IF FOUND THEN
        v_snapshot:=coalesce(v_item->'snapshot','{}'::jsonb);
        v_properties:=coalesce(v_snapshot->'properties','[]'::jsonb);
        v_weapon_name:=coalesce(v_snapshot->>'name',v_item->>'name','');
        v_weapon_category:=lower(coalesce(v_snapshot->>'weaponCategory',v_snapshot->>'category',''));
        v_class:=lower(coalesce(v_attacker.sheet_snapshot->>'class',''));
        IF v_properties ? 'F' OR v_properties ? 'finesse' THEN
          v_ability:=CASE
            WHEN coalesce((v_attacker.ability_scores->>'dex')::integer,10)
               > coalesce((v_attacker.ability_scores->>'str')::integer,10) THEN 'dex'
            ELSE 'str' END;
        END IF;
        v_formula:=coalesce(v_snapshot->>'damage','');
        v_damage_type:=lower(coalesce(v_snapshot->>'damageType','bludgeoning'));
        v_damage_type:=CASE v_damage_type
          WHEN 's' THEN 'slashing' WHEN 'kesici' THEN 'slashing'
          WHEN 'p' THEN 'piercing' WHEN 'delici' THEN 'piercing'
          WHEN 'b' THEN 'bludgeoning' WHEN 'ezici' THEN 'bludgeoning'
          ELSE v_damage_type END;
        v_damage_magical:=coalesce((v_snapshot->>'magical')::boolean,false);
        IF coalesce(v_item->>'attuned','false')='true'
           OR coalesce(v_item->>'magical','false')='true' THEN
          v_damage_magical:=true;
        END IF;
      END IF;
    ELSE
      SELECT profile INTO v_profile FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_attacker.actor_id
       ORDER BY revision DESC LIMIT 1;
      v_action:=NULL;
      IF v_profile IS NOT NULL THEN
        SELECT value INTO v_action FROM jsonb_array_elements(
          CASE WHEN jsonb_typeof(v_profile #> '{statBlock,actions}')='array'
            THEN v_profile #> '{statBlock,actions}' ELSE '[]'::jsonb END
        ) AS a(value)
        WHERE coalesce(value->>'attackType',value->>'attack_type',value->>'type','') ILIKE '%melee%'
           OR coalesce(value->>'description',value->>'text','') ILIKE '%Melee Weapon Attack%'
        LIMIT 1;
      END IF;
      IF v_action IS NOT NULL THEN
        v_formula:=coalesce(v_action->>'damage',v_action->>'damageDice',v_action->>'damage_dice','');
        v_damage_type:=lower(coalesce(v_action->>'damageType',v_action->>'damage_type','bludgeoning'));
        v_attack_bonus:=coalesce(nullif(v_action->>'attackBonus','')::integer,
          nullif(v_action->>'attack_bonus','')::integer,0);
        v_damage_flat:=coalesce(nullif(v_action->>'damageBonus','')::integer,
          nullif(v_action->>'damage_bonus','')::integer,0);
        v_damage_magical:=coalesce((v_action->>'magical')::boolean,false);
      END IF;
    END IF;

    v_ability_score:=coalesce((v_attacker.ability_scores->>v_ability)::integer,10);
    v_ability_mod:=floor((v_ability_score-10)::numeric/2)::integer;
    IF v_attacker.actor_type='player' THEN
      v_proficiency:=coalesce(
        nullif(v_attacker.sheet_snapshot->>'proficiencyBonus','')::integer,
        2+floor((greatest(1,coalesce(nullif(v_attacker.sheet_snapshot->>'level','')::integer,1))-1)/4)::integer
      );
      v_attack_bonus:=v_ability_mod+v_proficiency;
      IF v_formula IS NOT NULL AND v_formula<>'' THEN
        v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d([1-9][0-9]*)(?:[[:space:]]*\+[[:space:]]*([0-9]+))?$');
        IF v_match IS NOT NULL THEN
          v_dice_count:=v_match[1]::integer;
          v_dice_sides:=v_match[2]::integer;
          v_damage_flat:=v_ability_mod+coalesce(v_match[3]::integer,0);
        ELSE
          v_formula:='';
        END IF;
      END IF;
      IF v_formula IS NULL OR v_formula='' THEN
        -- The unarmed strike is always a legal melee attack and uses 1 + STR modifier.
        v_ability:='str';
        v_ability_score:=coalesce((v_attacker.ability_scores->>'str')::integer,10);
        v_ability_mod:=floor((v_ability_score-10)::numeric/2)::integer;
        v_attack_bonus:=v_ability_mod+v_proficiency;
        v_damage_flat:=1+v_ability_mod;
        v_damage_type:='bludgeoning';
        v_dice_count:=0;
        v_dice_sides:=0;
      END IF;
    ELSE
      IF v_action IS NULL OR coalesce(v_action->>'attackBonus',v_action->>'attack_bonus','')='' THEN
        v_proficiency:=coalesce(
          nullif(v_profile #>> '{statBlock,proficiencyBonus}','')::integer,2
        );
        v_attack_bonus:=v_ability_mod+v_proficiency;
      END IF;
      IF coalesce(v_formula,'')<>'' THEN
        v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d([0-9]+)(?:[[:space:]]*\+[[:space:]]*([0-9]+))?$');
        IF v_match IS NOT NULL THEN
          v_dice_count:=v_match[1]::integer;
          v_dice_sides:=v_match[2]::integer;
          v_damage_flat:=coalesce(nullif(v_action->>'damageBonus','')::integer,0)
            +coalesce(v_match[3]::integer,0);
        ELSE
          v_formula:='';
        END IF;
      END IF;
      IF coalesce(v_formula,'')='' THEN
        v_damage_flat:=1+v_ability_mod;
        v_damage_type:='bludgeoning';
        v_dice_count:=0;v_dice_sides:=0;
      END IF;
    END IF;

    IF v_damage_type NOT IN ('acid','bludgeoning','cold','fire','force','lightning',
      'necrotic','piercing','poison','psychic','radiant','slashing','thunder') THEN
      RAISE EXCEPTION 'V5_OA_DAMAGE_TYPE_INVALID';
    END IF;

    v_natural:=1+floor(random()*20)::integer;
    v_critical:=v_natural=20;
    v_target_ac:=v_target.armor_class;
    v_hit:=v_natural=20 OR (v_natural<>1 AND v_natural+v_attack_bonus>=v_target_ac);
    IF v_hit AND v_dice_count>0 THEN
      FOR v_dice_i IN 1..v_dice_count*CASE WHEN v_critical THEN 2 ELSE 1 END LOOP
        v_damage_dice:=v_damage_dice+(1+floor(random()*v_dice_sides)::integer);
      END LOOP;
    END IF;
    v_damage_total:=CASE WHEN v_hit THEN greatest(0,v_damage_dice+v_damage_flat) ELSE 0 END;
    v_result:=jsonb_build_object(
      'attack_type','opportunity_attack','attacker_actor_id',v_attacker.actor_id,
      'target_actor_id',v_target.actor_id,'weapon_name',coalesce(v_snapshot->>'name','Unarmed Strike'),
      'ability',v_ability,'natural',v_natural,'attack_bonus',v_attack_bonus,
      'total',v_natural+v_attack_bonus,'target_ac',v_target_ac,'hit',v_hit,
      'critical',v_critical,'damage_dice_total',v_damage_dice,
      'damage_flat',v_damage_flat,'damage_total',v_damage_total,
      'damage_type',v_damage_type,'magical',v_damage_magical
    );

    v_key:='opportunity-attack:'||p_window_id::text;
    v_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
      'window_id',p_window_id,'decision','attack','attacker_actor_id',v_attacker.actor_id,
      'target_actor_id',v_target.actor_id,'attack_result',v_result
    )::text,'UTF8')),'hex');
    v_effect_result:=public.gm_v5_apply_combat_effects_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,v_encounter.revision,p_gm_user_id,
      v_command_id,v_operation_id,v_request_id,v_key,v_digest,
      jsonb_build_array(jsonb_build_object(
        'type','damage','target_actor_id',v_target.actor_id,'source_actor_id',v_attacker.actor_id,
        'amount',v_damage_total,'damage_type',v_damage_type,
        'magical',v_damage_magical,'critical',v_critical AND v_hit
      ))
    );
    IF v_effect_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_effect_result;
    END IF;
    UPDATE gm_combat.combatant_reaction_states
       SET reaction_available=false,last_spent_at=clock_timestamp(),
           revision=revision+1,updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id
       AND actor_id=v_attacker.actor_id AND reaction_available;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'V5_OA_REACTION_ATOMIC_SPEND_FAILED';
    END IF;
    UPDATE gm_combat.opportunity_attack_windows_2014
       SET status='resolved',decision='attack',attack_result=v_result,
           resolution_request_id=v_request_id,resolution_digest=v_digest,
           resolved_at=clock_timestamp()
     WHERE window_id=p_window_id;
  ELSE
    v_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
      'window_id',p_window_id,'decision','pass'
    )::text,'UTF8')),'hex');
    UPDATE gm_combat.opportunity_attack_windows_2014
       SET status='passed',decision='pass',resolution_request_id=v_request_id,
           resolution_digest=v_digest,resolved_at=clock_timestamp()
     WHERE window_id=p_window_id;
    UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;
  END IF;

  SELECT count(*) INTO v_pending_count FROM gm_combat.opportunity_attack_windows_2014
   WHERE movement_id=v_move.movement_id AND step_index=v_window.step_index AND status='pending';
  IF v_pending_count>0 THEN
    RETURN jsonb_build_object('status','reaction_pending','movement_id',v_move.movement_id,
      'window_resolved',p_window_id,'decision',p_decision,'attack_result',v_result,
      'pending_windows',(SELECT coalesce(jsonb_agg(jsonb_build_object(
        'window_id',w.window_id,'attacker_actor_id',w.attacker_actor_id,
        'mover_actor_id',w.mover_actor_id),'[]'::jsonb)
        FROM gm_combat.opportunity_attack_windows_2014 w
       WHERE w.movement_id=v_move.movement_id AND w.step_index=v_window.step_index AND w.status='pending'));
  END IF;

  v_next:=gm_scene.resume_pending_movement_2014(v_move.movement_id);
  RETURN jsonb_build_object('status',v_next->>'status','window_resolved',p_window_id,
    'decision',p_decision,'attack_result',v_result,'continuation',v_next);
END;
$fn$;
ALTER FUNCTION public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)
  TO service_role;

COMMIT;
rogue.cunning_action.dash'$oa_old$,
    $oa_new$CASE WHEN p_option='disengage' THEN 'rogue.cunning_action.disengage' ELSE 'rogue.cunning_action.dash' END$oa_new$);
  EXECUTE v_definition;
END;
$patch_cunning_disengage$;

-- Expose the player's own Disengage flag in the authenticated turn-state read model.
DO $patch_player_disengage_read$
DECLARE
  v_definition text;
  v_old text:=E'''cunning_action_used'',v_turn.cunning_action_used,';
  v_new text:=E'''cunning_action_used'',v_turn.cunning_action_used,\n'
    ||E'    ''disengage_active'',v_turn.disengage_active,';
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_get_player_turn_state_v1(text,text)'::regprocedure
  ),E'\r','');
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_OA_PLAYER_DISENGAGE_READ_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_player_disengage_read$;

-- GM/service-role read model for a reconnecting GM.
CREATE OR REPLACE FUNCTION public.gm_v5_get_pending_opportunity_attacks_v1(
  p_room_id uuid,p_encounter_id uuid,p_gm_user_id uuid
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_combat
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_movement jsonb;
  v_windows jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_OA_READ_SERVICE_REQUIRED';
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id;
  IF NOT FOUND OR v_encounter.created_by<>p_gm_user_id OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','not_found');
  END IF;
  SELECT jsonb_build_object(
    'movement_id',m.movement_id,'mover_actor_id',m.mover_actor_id,
    'current_position',jsonb_build_object('x',m.current_x,'y',m.current_y),
    'next_step_index',m.next_step_index,'movement_spent_ft',m.movement_spent_ft,
    'path_length',jsonb_array_length(m.path),'status',m.status
  ) INTO v_movement
    FROM gm_combat.pending_movements_2014 m
   WHERE m.room_id=p_room_id AND m.encounter_id=p_encounter_id AND m.status='pending'
   ORDER BY m.created_at LIMIT 1;
  IF v_movement IS NULL THEN
    RETURN jsonb_build_object('status','none','encounter_id',p_encounter_id,
      'encounter_revision',v_encounter.revision);
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'window_id',w.window_id,'movement_id',w.movement_id,'step_index',w.step_index,
    'attacker_actor_id',w.attacker_actor_id,'mover_actor_id',w.mover_actor_id,
    'reach_ft',w.reach_ft,'from',jsonb_build_object('x',w.from_x,'y',w.from_y),
    'to',jsonb_build_object('x',w.to_x,'y',w.to_y),'status',w.status
  ) ORDER BY w.created_at,w.attacker_actor_id),'[]'::jsonb)
    INTO v_windows
    FROM gm_combat.opportunity_attack_windows_2014 w
   WHERE w.movement_id=(v_movement->>'movement_id')::uuid
     AND w.status='pending';
  RETURN jsonb_build_object('status','pending','encounter_id',p_encounter_id,
    'encounter_revision',v_encounter.revision,'movement',v_movement,'windows',v_windows);
END;
$fn$;
ALTER FUNCTION public.gm_v5_get_pending_opportunity_attacks_v1(uuid,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_pending_opportunity_attacks_v1(uuid,uuid,uuid)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_pending_opportunity_attacks_v1(uuid,uuid,uuid) TO service_role;

-- The attack is rolled from the GM-approved PC sheet or NPC combat profile.
-- The client supplies only the decision and pending window identity.
CREATE OR REPLACE FUNCTION public.gm_v5_resolve_opportunity_attack_v1(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_gm_user_id uuid,p_window_id uuid,p_decision text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_scene,gm_s02
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.opportunity_attack_windows_2014%ROWTYPE;
  v_move gm_combat.pending_movements_2014%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_profile jsonb;
  v_item jsonb;
  v_snapshot jsonb;
  v_inventory jsonb;
  v_properties jsonb;
  v_action jsonb;
  v_weapon_name text;
  v_weapon_category text;
  v_weapon_proficient boolean:=false;
  v_class text;
  v_ability text:='str';
  v_ability_score integer;
  v_ability_mod integer;
  v_proficiency integer;
  v_attack_bonus integer;
  v_target_ac integer;
  v_natural integer;
  v_critical boolean;
  v_hit boolean;
  v_dice_count integer:=0;
  v_dice_sides integer:=0;
  v_damage_flat integer:=0;
  v_damage_dice integer:=0;
  v_damage_total integer:=0;
  v_damage_type text:='bludgeoning';
  v_damage_magical boolean:=false;
  v_formula text;
  v_match text[];
  v_rolls jsonb:='[]'::jsonb;
  v_dice_i integer;
  v_result jsonb;
  v_effect_result jsonb;
  v_command_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_request_id uuid:=gen_random_uuid();
  v_digest text;
  v_key text;
  v_next jsonb;
  v_state gm_combat.combatant_reaction_states%ROWTYPE;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_OA_RESOLVE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_gm_user_id IS NULL OR p_window_id IS NULL
     OR p_decision IS NULL OR p_decision NOT IN ('attack','pass') THEN
    RAISE EXCEPTION 'V5_OA_RESOLVE_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND world_id=p_world_id AND campaign_id=p_campaign_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' OR v_encounter.created_by<>p_gm_user_id THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_OA_ENCOUNTER_OR_GM_INVALID');
  END IF;

  SELECT * INTO v_window FROM gm_combat.opportunity_attack_windows_2014
   WHERE window_id=p_window_id AND room_id=p_room_id AND encounter_id=p_encounter_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found','error_code','V5_OA_WINDOW_NOT_FOUND'); END IF;
  IF v_window.status<>'pending' THEN
    IF v_window.decision=p_decision THEN
      RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,
        'decision',v_window.decision,'attack_result',v_window.attack_result,
        'encounter_revision',v_encounter.revision);
    END IF;
    RETURN jsonb_build_object('status','conflict','error_code','V5_OA_WINDOW_ALREADY_RESOLVED');
  END IF;
  IF v_encounter.revision<>p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_OA_ENCOUNTER_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_move FROM gm_combat.pending_movements_2014
   WHERE movement_id=v_window.movement_id AND status='pending' FOR UPDATE;
  IF NOT FOUND OR v_move.encounter_id<>p_encounter_id
     OR v_move.next_step_index<>v_window.step_index THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_OA_MOVEMENT_NOT_PENDING');
  END IF;

  SELECT * INTO v_state FROM gm_combat.combatant_reaction_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=v_window.attacker_actor_id FOR UPDATE;
  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=v_window.attacker_actor_id FOR UPDATE;
  IF NOT FOUND OR v_attacker.hit_points<=0 THEN
    UPDATE gm_combat.opportunity_attack_windows_2014
       SET status='skipped',decision=p_decision,resolved_at=clock_timestamp()
     WHERE window_id=p_window_id;
    v_next:=gm_scene.resume_pending_movement_2014(v_move.movement_id);
    RETURN jsonb_build_object('status','skipped','reason','attacker_unavailable','continuation',v_next);
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=v_window.mover_actor_id FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    UPDATE gm_combat.opportunity_attack_windows_2014
       SET status='skipped',decision=p_decision,resolved_at=clock_timestamp()
     WHERE window_id=p_window_id;
    v_next:=gm_scene.resume_pending_movement_2014(v_move.movement_id);
    RETURN jsonb_build_object('status','skipped','reason','mover_unavailable','continuation',v_next);
  END IF;

  IF p_decision='attack' THEN
    IF v_state.actor_id IS NULL OR NOT v_state.reaction_available
       OR v_attacker.hit_points<=0 OR EXISTS (
        SELECT 1 FROM jsonb_array_elements(coalesce(v_attacker.conditions,'[]'::jsonb)) c(value)
         WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
           IN ('incapacitated','unconscious','paralyzed','petrified','stunned','blinded')
       ) THEN
      UPDATE gm_combat.opportunity_attack_windows_2014
         SET status='skipped',decision='attack',resolved_at=clock_timestamp()
       WHERE window_id=p_window_id;
      v_next:=gm_scene.resume_pending_movement_2014(v_move.movement_id);
      RETURN jsonb_build_object('status','skipped','reason','reaction_not_available','continuation',v_next);
    END IF;

    IF v_attacker.actor_type='player' THEN
      v_inventory:=coalesce(v_attacker.sheet_snapshot #> '{inventoryState,items}','[]'::jsonb);
      SELECT value INTO v_item FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_inventory)='array' THEN v_inventory ELSE '[]'::jsonb END
      ) WHERE value->>'equippedSlot'='mainHand'
          AND coalesce(value->>'quantity','1') ~ '^[0-9]+
          v_ability:=CASE
            WHEN coalesce((v_attacker.ability_scores->>'dex')::integer,10)
               > coalesce((v_attacker.ability_scores->>'str')::integer,10) THEN 'dex'
            ELSE 'str' END;
        END IF;
        v_formula:=coalesce(v_snapshot->>'damage','');
        v_damage_type:=lower(coalesce(v_snapshot->>'damageType','bludgeoning'));
        v_damage_type:=CASE v_damage_type
          WHEN 's' THEN 'slashing' WHEN 'kesici' THEN 'slashing'
          WHEN 'p' THEN 'piercing' WHEN 'delici' THEN 'piercing'
          WHEN 'b' THEN 'bludgeoning' WHEN 'ezici' THEN 'bludgeoning'
          ELSE v_damage_type END;
        v_damage_magical:=coalesce((v_snapshot->>'magical')::boolean,false);
        IF coalesce(v_item->>'attuned','false')='true'
           OR coalesce(v_item->>'magical','false')='true' THEN
          v_damage_magical:=true;
        END IF;
        v_weapon_proficient:=EXISTS (
          SELECT 1 FROM jsonb_array_elements_text(
            CASE WHEN jsonb_typeof(v_attacker.sheet_snapshot->'weaponProficiencies')='array'
              THEN v_attacker.sheet_snapshot->'weaponProficiencies' ELSE '[]'::jsonb END
          ) p(value)
           WHERE lower(p.value) IN ('all','tüm silahlar','tum silahlar')
              OR lower(p.value) LIKE '%'||lower(v_weapon_name)||'%'
              OR lower(p.value) LIKE '%'||lower(coalesce(v_snapshot->>'weaponSourceName',''))||'%'
        ) OR EXISTS (
          SELECT 1 FROM jsonb_array_elements_text(
            CASE WHEN jsonb_typeof(v_attacker.sheet_snapshot->'classWeaponProficiencies')='array'
              THEN v_attacker.sheet_snapshot->'classWeaponProficiencies' ELSE '[]'::jsonb END
          ) p(value)
           WHERE lower(p.value) IN ('all','tüm silahlar','tum silahlar')
              OR lower(p.value) LIKE '%'||lower(v_weapon_name)||'%'
              OR lower(p.value) LIKE '%'||lower(coalesce(v_snapshot->>'weaponSourceName',''))||'%'
        );
        IF NOT v_weapon_proficient THEN
          v_weapon_proficient:=CASE
            WHEN v_class IN ('fighter','savaşçı','savasci','barbarian','barbar','paladin','ranger','korucu')
              THEN v_weapon_category IN ('basit','simple','askeri','martial')
            WHEN v_class IN ('bard','ozan','büyücü ozan')
              THEN v_weapon_category IN ('basit','simple')
                OR lower(v_weapon_name) IN ('el arbaleti','hand crossbow','uzun kılıç','longsword','rapier','kısa kılıç','shortsword')
            WHEN v_class IN ('cleric','rahip') THEN v_weapon_category IN ('basit','simple')
            WHEN v_class='druid'
              THEN lower(v_weapon_name) IN ('sopa','club','hançer','dagger','dart','javelin','topuz','mace','asa','quarterstaff','scimitar','sickle','sling','mızrak','spear')
            WHEN v_class IN ('monk','keşiş','kesiş')
              THEN (v_weapon_category IN ('basit','simple') AND coalesce(v_snapshot->>'weaponKindCode','')<>'R')
                OR lower(v_weapon_name) IN ('kısa kılıç','shortsword')
            WHEN v_class IN ('rogue','haydut')
              THEN v_weapon_category IN ('basit','simple')
                OR lower(v_weapon_name) IN ('el arbaleti','hand crossbow','uzun kılıç','longsword','rapier','kısa kılıç','shortsword')
            WHEN v_class IN ('sorcerer','büyücü','warlock','wizard')
              THEN lower(v_weapon_name) IN ('hançer','dagger','dart','sapan','sling','asa','quarterstaff','hafif arbalet','light crossbow')
            ELSE false
          END;
        END IF;
      END IF;
    ELSE
      SELECT profile INTO v_profile FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_attacker.actor_id
       ORDER BY revision DESC LIMIT 1;
      v_action:=NULL;
      IF v_profile IS NOT NULL THEN
        SELECT value INTO v_action FROM jsonb_array_elements(
          CASE WHEN jsonb_typeof(v_profile #> '{statBlock,actions}')='array'
            THEN v_profile #> '{statBlock,actions}' ELSE '[]'::jsonb END
        ) AS a(value)
        WHERE coalesce(value->>'attackType',value->>'attack_type',value->>'type','') ILIKE '%melee%'
           OR coalesce(value->>'description',value->>'text','') ILIKE '%Melee Weapon Attack%'
        LIMIT 1;
      END IF;
      IF v_action IS NOT NULL THEN
        v_formula:=coalesce(v_action->>'damage',v_action->>'damageDice',v_action->>'damage_dice','');
        v_damage_type:=lower(coalesce(v_action->>'damageType',v_action->>'damage_type','bludgeoning'));
        v_attack_bonus:=coalesce(nullif(v_action->>'attackBonus','')::integer,
          nullif(v_action->>'attack_bonus','')::integer,0);
        v_damage_flat:=coalesce(nullif(v_action->>'damageBonus','')::integer,
          nullif(v_action->>'damage_bonus','')::integer,0);
        v_damage_magical:=coalesce((v_action->>'magical')::boolean,false);
      END IF;
    END IF;

    v_ability_score:=coalesce((v_attacker.ability_scores->>v_ability)::integer,10);
    v_ability_mod:=floor((v_ability_score-10)::numeric/2)::integer;
    IF v_attacker.actor_type='player' THEN
      v_proficiency:=coalesce(
        nullif(v_attacker.sheet_snapshot->>'proficiencyBonus','')::integer,
        2+floor((greatest(1,coalesce(nullif(v_attacker.sheet_snapshot->>'level','')::integer,1))-1)/4)::integer
      );
      v_attack_bonus:=v_ability_mod+CASE WHEN v_snapshot IS NULL OR v_weapon_proficient THEN v_proficiency ELSE 0 END;
      IF v_formula IS NOT NULL AND v_formula<>'' THEN
        v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d([1-9][0-9]*)(?:[[:space:]]*\+[[:space:]]*([0-9]+))?$');
        IF v_match IS NOT NULL THEN
          v_dice_count:=v_match[1]::integer;
          v_dice_sides:=v_match[2]::integer;
          v_damage_flat:=v_ability_mod+coalesce(v_match[3]::integer,0);
        ELSE
          v_formula:='';
        END IF;
      END IF;
      IF v_formula IS NULL OR v_formula='' THEN
        -- The unarmed strike is always a legal melee attack and uses 1 + STR modifier.
        v_ability:='str';
        v_ability_score:=coalesce((v_attacker.ability_scores->>'str')::integer,10);
        v_ability_mod:=floor((v_ability_score-10)::numeric/2)::integer;
        v_attack_bonus:=v_ability_mod+v_proficiency;
        v_damage_flat:=1+v_ability_mod;
        v_damage_type:='bludgeoning';
        v_dice_count:=0;
        v_dice_sides:=0;
      END IF;
    ELSE
      IF v_action IS NULL OR coalesce(v_action->>'attackBonus',v_action->>'attack_bonus','')='' THEN
        v_proficiency:=coalesce(
          nullif(v_profile #>> '{statBlock,proficiencyBonus}','')::integer,2
        );
        v_attack_bonus:=v_ability_mod+v_proficiency;
      END IF;
      IF coalesce(v_formula,'')<>'' THEN
        v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d([0-9]+)(?:[[:space:]]*\+[[:space:]]*([0-9]+))?$');
        IF v_match IS NOT NULL THEN
          v_dice_count:=v_match[1]::integer;
          v_dice_sides:=v_match[2]::integer;
          v_damage_flat:=coalesce(nullif(v_action->>'damageBonus','')::integer,0)
            +coalesce(v_match[3]::integer,0);
        ELSE
          v_formula:='';
        END IF;
      END IF;
      IF coalesce(v_formula,'')='' THEN
        v_damage_flat:=1+v_ability_mod;
        v_damage_type:='bludgeoning';
        v_dice_count:=0;v_dice_sides:=0;
      END IF;
    END IF;

    IF v_damage_type NOT IN ('acid','bludgeoning','cold','fire','force','lightning',
      'necrotic','piercing','poison','psychic','radiant','slashing','thunder') THEN
      RAISE EXCEPTION 'V5_OA_DAMAGE_TYPE_INVALID';
    END IF;

    v_natural:=1+floor(random()*20)::integer;
    v_critical:=v_natural=20;
    v_target_ac:=v_target.armor_class;
    v_hit:=v_natural=20 OR (v_natural<>1 AND v_natural+v_attack_bonus>=v_target_ac);
    IF v_hit AND v_dice_count>0 THEN
      FOR v_dice_i IN 1..v_dice_count*CASE WHEN v_critical THEN 2 ELSE 1 END LOOP
        v_damage_dice:=v_damage_dice+(1+floor(random()*v_dice_sides)::integer);
      END LOOP;
    END IF;
    v_damage_total:=CASE WHEN v_hit THEN greatest(0,v_damage_dice+v_damage_flat) ELSE 0 END;
    v_result:=jsonb_build_object(
      'attack_type','opportunity_attack','attacker_actor_id',v_attacker.actor_id,
      'target_actor_id',v_target.actor_id,'weapon_name',coalesce(v_snapshot->>'name','Unarmed Strike'),
      'ability',v_ability,'natural',v_natural,'attack_bonus',v_attack_bonus,
      'total',v_natural+v_attack_bonus,'target_ac',v_target_ac,'hit',v_hit,
      'critical',v_critical,'damage_dice_total',v_damage_dice,
      'damage_flat',v_damage_flat,'damage_total',v_damage_total,
      'damage_type',v_damage_type,'magical',v_damage_magical
    );

    v_key:='opportunity-attack:'||p_window_id::text;
    v_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
      'window_id',p_window_id,'decision','attack','attacker_actor_id',v_attacker.actor_id,
      'target_actor_id',v_target.actor_id,'attack_result',v_result
    )::text,'UTF8')),'hex');
    v_effect_result:=public.gm_v5_apply_combat_effects_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,v_encounter.revision,p_gm_user_id,
      v_command_id,v_operation_id,v_request_id,v_key,v_digest,
      jsonb_build_array(jsonb_build_object(
        'type','damage','target_actor_id',v_target.actor_id,'source_actor_id',v_attacker.actor_id,
        'amount',v_damage_total,'damage_type',v_damage_type,
        'magical',v_damage_magical,'critical',v_critical AND v_hit
      ))
    );
    IF v_effect_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_effect_result;
    END IF;
    UPDATE gm_combat.combatant_reaction_states
       SET reaction_available=false,last_spent_at=clock_timestamp(),
           revision=revision+1,updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id
       AND actor_id=v_attacker.actor_id AND reaction_available;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'V5_OA_REACTION_ATOMIC_SPEND_FAILED';
    END IF;
    UPDATE gm_combat.opportunity_attack_windows_2014
       SET status='resolved',decision='attack',attack_result=v_result,
           resolution_request_id=v_request_id,resolution_digest=v_digest,
           resolved_at=clock_timestamp()
     WHERE window_id=p_window_id;
  ELSE
    v_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
      'window_id',p_window_id,'decision','pass'
    )::text,'UTF8')),'hex');
    UPDATE gm_combat.opportunity_attack_windows_2014
       SET status='passed',decision='pass',resolution_request_id=v_request_id,
           resolution_digest=v_digest,resolved_at=clock_timestamp()
     WHERE window_id=p_window_id;
    UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;
  END IF;

  SELECT count(*) INTO v_pending_count FROM gm_combat.opportunity_attack_windows_2014
   WHERE movement_id=v_move.movement_id AND step_index=v_window.step_index AND status='pending';
  IF v_pending_count>0 THEN
    RETURN jsonb_build_object('status','reaction_pending','movement_id',v_move.movement_id,
      'window_resolved',p_window_id,'decision',p_decision,'attack_result',v_result,
      'pending_windows',(SELECT coalesce(jsonb_agg(jsonb_build_object(
        'window_id',w.window_id,'attacker_actor_id',w.attacker_actor_id,
        'mover_actor_id',w.mover_actor_id),'[]'::jsonb)
        FROM gm_combat.opportunity_attack_windows_2014 w
       WHERE w.movement_id=v_move.movement_id AND w.step_index=v_window.step_index AND w.status='pending'));
  END IF;

  v_next:=gm_scene.resume_pending_movement_2014(v_move.movement_id);
  RETURN jsonb_build_object('status',v_next->>'status','window_resolved',p_window_id,
    'decision',p_decision,'attack_result',v_result,'continuation',v_next);
END;
$fn$;
ALTER FUNCTION public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)
  TO service_role;

COMMIT;

          AND (value->>'quantity')::integer>0
          AND value #>> '{snapshot,category}'='weapon'
          AND coalesce(value #>> '{snapshot,weaponKindCode}','M')='M'
          AND NOT (coalesce(value #> '{snapshot,properties}','[]'::jsonb) ? 'A')
      LIMIT 1;
      IF FOUND THEN
        v_snapshot:=coalesce(v_item->'snapshot','{}'::jsonb);
        v_properties:=coalesce(v_snapshot->'properties','[]'::jsonb);
        v_weapon_name:=coalesce(v_snapshot->>'name',v_item->>'name','');
        v_weapon_category:=lower(coalesce(v_snapshot->>'weaponCategory',v_snapshot->>'category',''));
        v_class:=lower(coalesce(v_attacker.sheet_snapshot->>'class',''));
        IF v_properties ? 'F' OR v_properties ? 'finesse' THEN
          v_ability:=CASE
            WHEN coalesce((v_attacker.ability_scores->>'dex')::integer,10)
               > coalesce((v_attacker.ability_scores->>'str')::integer,10) THEN 'dex'
            ELSE 'str' END;
        END IF;
        v_formula:=coalesce(v_snapshot->>'damage','');
        v_damage_type:=lower(coalesce(v_snapshot->>'damageType','bludgeoning'));
        v_damage_type:=CASE v_damage_type
          WHEN 's' THEN 'slashing' WHEN 'kesici' THEN 'slashing'
          WHEN 'p' THEN 'piercing' WHEN 'delici' THEN 'piercing'
          WHEN 'b' THEN 'bludgeoning' WHEN 'ezici' THEN 'bludgeoning'
          ELSE v_damage_type END;
        v_damage_magical:=coalesce((v_snapshot->>'magical')::boolean,false);
        IF coalesce(v_item->>'attuned','false')='true'
           OR coalesce(v_item->>'magical','false')='true' THEN
          v_damage_magical:=true;
        END IF;
      END IF;
    ELSE
      SELECT profile INTO v_profile FROM gm_combat.npc_combat_profiles
       WHERE room_id=p_room_id AND actor_id=v_attacker.actor_id
       ORDER BY revision DESC LIMIT 1;
      v_action:=NULL;
      IF v_profile IS NOT NULL THEN
        SELECT value INTO v_action FROM jsonb_array_elements(
          CASE WHEN jsonb_typeof(v_profile #> '{statBlock,actions}')='array'
            THEN v_profile #> '{statBlock,actions}' ELSE '[]'::jsonb END
        ) AS a(value)
        WHERE coalesce(value->>'attackType',value->>'attack_type',value->>'type','') ILIKE '%melee%'
           OR coalesce(value->>'description',value->>'text','') ILIKE '%Melee Weapon Attack%'
        LIMIT 1;
      END IF;
      IF v_action IS NOT NULL THEN
        v_formula:=coalesce(v_action->>'damage',v_action->>'damageDice',v_action->>'damage_dice','');
        v_damage_type:=lower(coalesce(v_action->>'damageType',v_action->>'damage_type','bludgeoning'));
        v_attack_bonus:=coalesce(nullif(v_action->>'attackBonus','')::integer,
          nullif(v_action->>'attack_bonus','')::integer,0);
        v_damage_flat:=coalesce(nullif(v_action->>'damageBonus','')::integer,
          nullif(v_action->>'damage_bonus','')::integer,0);
        v_damage_magical:=coalesce((v_action->>'magical')::boolean,false);
      END IF;
    END IF;

    v_ability_score:=coalesce((v_attacker.ability_scores->>v_ability)::integer,10);
    v_ability_mod:=floor((v_ability_score-10)::numeric/2)::integer;
    IF v_attacker.actor_type='player' THEN
      v_proficiency:=coalesce(
        nullif(v_attacker.sheet_snapshot->>'proficiencyBonus','')::integer,
        2+floor((greatest(1,coalesce(nullif(v_attacker.sheet_snapshot->>'level','')::integer,1))-1)/4)::integer
      );
      v_attack_bonus:=v_ability_mod+v_proficiency;
      IF v_formula IS NOT NULL AND v_formula<>'' THEN
        v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d([1-9][0-9]*)(?:[[:space:]]*\+[[:space:]]*([0-9]+))?$');
        IF v_match IS NOT NULL THEN
          v_dice_count:=v_match[1]::integer;
          v_dice_sides:=v_match[2]::integer;
          v_damage_flat:=v_ability_mod+coalesce(v_match[3]::integer,0);
        ELSE
          v_formula:='';
        END IF;
      END IF;
      IF v_formula IS NULL OR v_formula='' THEN
        -- The unarmed strike is always a legal melee attack and uses 1 + STR modifier.
        v_ability:='str';
        v_ability_score:=coalesce((v_attacker.ability_scores->>'str')::integer,10);
        v_ability_mod:=floor((v_ability_score-10)::numeric/2)::integer;
        v_attack_bonus:=v_ability_mod+v_proficiency;
        v_damage_flat:=1+v_ability_mod;
        v_damage_type:='bludgeoning';
        v_dice_count:=0;
        v_dice_sides:=0;
      END IF;
    ELSE
      IF v_action IS NULL OR coalesce(v_action->>'attackBonus',v_action->>'attack_bonus','')='' THEN
        v_proficiency:=coalesce(
          nullif(v_profile #>> '{statBlock,proficiencyBonus}','')::integer,2
        );
        v_attack_bonus:=v_ability_mod+v_proficiency;
      END IF;
      IF coalesce(v_formula,'')<>'' THEN
        v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d([0-9]+)(?:[[:space:]]*\+[[:space:]]*([0-9]+))?$');
        IF v_match IS NOT NULL THEN
          v_dice_count:=v_match[1]::integer;
          v_dice_sides:=v_match[2]::integer;
          v_damage_flat:=coalesce(nullif(v_action->>'damageBonus','')::integer,0)
            +coalesce(v_match[3]::integer,0);
        ELSE
          v_formula:='';
        END IF;
      END IF;
      IF coalesce(v_formula,'')='' THEN
        v_damage_flat:=1+v_ability_mod;
        v_damage_type:='bludgeoning';
        v_dice_count:=0;v_dice_sides:=0;
      END IF;
    END IF;

    IF v_damage_type NOT IN ('acid','bludgeoning','cold','fire','force','lightning',
      'necrotic','piercing','poison','psychic','radiant','slashing','thunder') THEN
      RAISE EXCEPTION 'V5_OA_DAMAGE_TYPE_INVALID';
    END IF;

    v_natural:=1+floor(random()*20)::integer;
    v_critical:=v_natural=20;
    v_target_ac:=v_target.armor_class;
    v_hit:=v_natural=20 OR (v_natural<>1 AND v_natural+v_attack_bonus>=v_target_ac);
    IF v_hit AND v_dice_count>0 THEN
      FOR v_dice_i IN 1..v_dice_count*CASE WHEN v_critical THEN 2 ELSE 1 END LOOP
        v_damage_dice:=v_damage_dice+(1+floor(random()*v_dice_sides)::integer);
      END LOOP;
    END IF;
    v_damage_total:=CASE WHEN v_hit THEN greatest(0,v_damage_dice+v_damage_flat) ELSE 0 END;
    v_result:=jsonb_build_object(
      'attack_type','opportunity_attack','attacker_actor_id',v_attacker.actor_id,
      'target_actor_id',v_target.actor_id,'weapon_name',coalesce(v_snapshot->>'name','Unarmed Strike'),
      'ability',v_ability,'natural',v_natural,'attack_bonus',v_attack_bonus,
      'total',v_natural+v_attack_bonus,'target_ac',v_target_ac,'hit',v_hit,
      'critical',v_critical,'damage_dice_total',v_damage_dice,
      'damage_flat',v_damage_flat,'damage_total',v_damage_total,
      'damage_type',v_damage_type,'magical',v_damage_magical
    );

    v_key:='opportunity-attack:'||p_window_id::text;
    v_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
      'window_id',p_window_id,'decision','attack','attacker_actor_id',v_attacker.actor_id,
      'target_actor_id',v_target.actor_id,'attack_result',v_result
    )::text,'UTF8')),'hex');
    v_effect_result:=public.gm_v5_apply_combat_effects_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,v_encounter.revision,p_gm_user_id,
      v_command_id,v_operation_id,v_request_id,v_key,v_digest,
      jsonb_build_array(jsonb_build_object(
        'type','damage','target_actor_id',v_target.actor_id,'source_actor_id',v_attacker.actor_id,
        'amount',v_damage_total,'damage_type',v_damage_type,
        'magical',v_damage_magical,'critical',v_critical AND v_hit
      ))
    );
    IF v_effect_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_effect_result;
    END IF;
    UPDATE gm_combat.combatant_reaction_states
       SET reaction_available=false,last_spent_at=clock_timestamp(),
           revision=revision+1,updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id
       AND actor_id=v_attacker.actor_id AND reaction_available;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'V5_OA_REACTION_ATOMIC_SPEND_FAILED';
    END IF;
    UPDATE gm_combat.opportunity_attack_windows_2014
       SET status='resolved',decision='attack',attack_result=v_result,
           resolution_request_id=v_request_id,resolution_digest=v_digest,
           resolved_at=clock_timestamp()
     WHERE window_id=p_window_id;
  ELSE
    v_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
      'window_id',p_window_id,'decision','pass'
    )::text,'UTF8')),'hex');
    UPDATE gm_combat.opportunity_attack_windows_2014
       SET status='passed',decision='pass',resolution_request_id=v_request_id,
           resolution_digest=v_digest,resolved_at=clock_timestamp()
     WHERE window_id=p_window_id;
    UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;
  END IF;

  SELECT count(*) INTO v_pending_count FROM gm_combat.opportunity_attack_windows_2014
   WHERE movement_id=v_move.movement_id AND step_index=v_window.step_index AND status='pending';
  IF v_pending_count>0 THEN
    RETURN jsonb_build_object('status','reaction_pending','movement_id',v_move.movement_id,
      'window_resolved',p_window_id,'decision',p_decision,'attack_result',v_result,
      'pending_windows',(SELECT coalesce(jsonb_agg(jsonb_build_object(
        'window_id',w.window_id,'attacker_actor_id',w.attacker_actor_id,
        'mover_actor_id',w.mover_actor_id),'[]'::jsonb)
        FROM gm_combat.opportunity_attack_windows_2014 w
       WHERE w.movement_id=v_move.movement_id AND w.step_index=v_window.step_index AND w.status='pending'));
  END IF;

  v_next:=gm_scene.resume_pending_movement_2014(v_move.movement_id);
  RETURN jsonb_build_object('status',v_next->>'status','window_resolved',p_window_id,
    'decision',p_decision,'attack_result',v_result,'continuation',v_next);
END;
$fn$;
ALTER FUNCTION public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)
  TO service_role;

COMMIT;
