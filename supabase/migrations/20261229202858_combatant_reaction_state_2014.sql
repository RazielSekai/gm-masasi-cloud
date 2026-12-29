-- D&D 5e 2014: reaction availability belongs to each combatant in each encounter.
-- The legacy turn_economy.reaction_used bit is retained for schema compatibility only.
BEGIN;

CREATE TABLE gm_combat.combatant_reaction_states (
  room_id uuid NOT NULL,
  encounter_id uuid NOT NULL,
  actor_id text NOT NULL CHECK (length(actor_id) BETWEEN 1 AND 100),
  actor_type text NOT NULL CHECK (actor_type IN ('player','npc')),
  reaction_available boolean NOT NULL DEFAULT true,
  last_spent_at timestamptz,
  last_refreshed_round integer NOT NULL DEFAULT 1 CHECK (last_refreshed_round >= 1),
  last_refreshed_turn_index integer NOT NULL DEFAULT 0 CHECK (last_refreshed_turn_index >= 0),
  revision bigint NOT NULL DEFAULT 1 CHECK (revision >= 1),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (encounter_id,actor_id),
  CONSTRAINT combatant_reaction_state_combatant_fk
    FOREIGN KEY (room_id,encounter_id,actor_id)
    REFERENCES gm_combat.combatant_states(room_id,encounter_id,actor_id)
    ON DELETE CASCADE
);

CREATE INDEX combatant_reaction_states_available_idx
  ON gm_combat.combatant_reaction_states(room_id,encounter_id,reaction_available);

COMMENT ON TABLE gm_combat.combatant_reaction_states IS
  'D&D 5e 2014: one independent reaction availability state per combatant per encounter; refresh only when that combatant starts its own turn.';
COMMENT ON COLUMN gm_combat.turn_economy.reaction_used IS
  'Legacy compatibility bit. Independent reaction availability is owned by gm_combat.combatant_reaction_states.';

ALTER TABLE gm_combat.combatant_reaction_states OWNER TO postgres;
ALTER TABLE gm_combat.combatant_reaction_states ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.combatant_reaction_states FROM PUBLIC,anon,authenticated,service_role;

-- Backfill active/paused encounters without overwriting an existing spent reaction.
INSERT INTO gm_combat.combatant_reaction_states (
  room_id,encounter_id,actor_id,actor_type,reaction_available,
  last_refreshed_round,last_refreshed_turn_index
)
SELECT c.room_id,c.encounter_id,c.actor_id,c.actor_type,true,
       greatest(coalesce(nullif(e.initiative_state->>'round','')::integer,1),1),
       greatest(coalesce(nullif(e.initiative_state->>'turn_index','')::integer,0),0)
  FROM gm_combat.combatant_states c
  JOIN gm_combat.encounters e
    ON e.encounter_id=c.encounter_id AND e.room_id=c.room_id
 WHERE e.status IN ('active','paused')
ON CONFLICT (encounter_id,actor_id) DO NOTHING;

-- Any combatant added after encounter activation receives its own fresh reaction.
CREATE OR REPLACE FUNCTION gm_combat.seed_combatant_reaction_state_2014()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,gm_combat
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
BEGIN
  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE encounter_id=NEW.encounter_id AND room_id=NEW.room_id;
  IF NOT FOUND OR v_encounter.status NOT IN ('active','paused') THEN
    RETURN NEW;
  END IF;

  INSERT INTO gm_combat.combatant_reaction_states (
    room_id,encounter_id,actor_id,actor_type,reaction_available,
    last_refreshed_round,last_refreshed_turn_index
  ) VALUES (
    NEW.room_id,NEW.encounter_id,NEW.actor_id,NEW.actor_type,true,
    greatest(coalesce(nullif(v_encounter.initiative_state->>'round','')::integer,1),1),
    greatest(coalesce(nullif(v_encounter.initiative_state->>'turn_index','')::integer,0),0)
  )
  ON CONFLICT (encounter_id,actor_id) DO NOTHING;

  RETURN NEW;
END;
$fn$;
ALTER FUNCTION gm_combat.seed_combatant_reaction_state_2014() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.seed_combatant_reaction_state_2014() FROM PUBLIC,anon,authenticated,service_role;

CREATE TRIGGER gm_combat_seed_combatant_reaction_state_2014
AFTER INSERT ON gm_combat.combatant_states
FOR EACH ROW
EXECUTE FUNCTION gm_combat.seed_combatant_reaction_state_2014();

-- D&D 5e 2014: a creature regains its reaction at the start of its own turn.
-- This trigger refreshes only the newly active actor, never the whole encounter.
CREATE OR REPLACE FUNCTION gm_combat.refresh_combatant_reaction_on_turn_start_2014()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,gm_combat
AS $fn$
DECLARE
  v_previous_actor text;
  v_next_actor text;
  v_next_round integer;
  v_next_turn_index integer;
BEGIN
  IF NEW.status IS DISTINCT FROM 'active' OR NEW.initiative_state IS NULL THEN
    RETURN NEW;
  END IF;

  v_previous_actor:=coalesce(
    nullif(OLD.initiative_state->>'current_actor_id',''),
    OLD.initiative_state->'order'
      ->coalesce(nullif(OLD.initiative_state->>'turn_index','')::integer,0)
      ->>'actor_id'
  );
  v_next_round:=greatest(coalesce(nullif(NEW.initiative_state->>'round','')::integer,1),1);
  v_next_turn_index:=greatest(coalesce(nullif(NEW.initiative_state->>'turn_index','')::integer,0),0);
  v_next_actor:=coalesce(
    nullif(NEW.initiative_state->>'current_actor_id',''),
    NEW.initiative_state->'order'->v_next_turn_index->>'actor_id'
  );

  IF v_next_actor IS NULL OR v_next_actor IS NOT DISTINCT FROM v_previous_actor THEN
    RETURN NEW;
  END IF;

  INSERT INTO gm_combat.combatant_reaction_states (
    room_id,encounter_id,actor_id,actor_type,reaction_available,
    last_refreshed_round,last_refreshed_turn_index
  )
  SELECT c.room_id,c.encounter_id,c.actor_id,c.actor_type,true,
         v_next_round,v_next_turn_index
    FROM gm_combat.combatant_states c
   WHERE c.room_id=NEW.room_id AND c.encounter_id=NEW.encounter_id
     AND c.actor_id=v_next_actor
  ON CONFLICT (encounter_id,actor_id) DO UPDATE
     SET reaction_available=true,
         last_refreshed_round=EXCLUDED.last_refreshed_round,
         last_refreshed_turn_index=EXCLUDED.last_refreshed_turn_index,
         revision=gm_combat.combatant_reaction_states.revision+1,
         updated_at=clock_timestamp()
   WHERE gm_combat.combatant_reaction_states.reaction_available IS DISTINCT FROM true
      OR gm_combat.combatant_reaction_states.last_refreshed_round
           IS DISTINCT FROM EXCLUDED.last_refreshed_round
      OR gm_combat.combatant_reaction_states.last_refreshed_turn_index
           IS DISTINCT FROM EXCLUDED.last_refreshed_turn_index;

  RETURN NEW;
END;
$fn$;
ALTER FUNCTION gm_combat.refresh_combatant_reaction_on_turn_start_2014() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.refresh_combatant_reaction_on_turn_start_2014() FROM PUBLIC,anon,authenticated,service_role;

CREATE TRIGGER gm_combat_refresh_combatant_reaction_on_turn_start_2014
AFTER UPDATE OF initiative_state ON gm_combat.encounters
FOR EACH ROW
EXECUTE FUNCTION gm_combat.refresh_combatant_reaction_on_turn_start_2014();

-- The player read model now exposes this player's own encounter-scoped reaction,
-- and keeps the legacy reaction_used response field with the correct per-actor meaning.
DO $patch_player_turn_state$
DECLARE
  v_definition text;
  v_old text := $needle$'reaction_used',v_turn.reaction_used,$needle$;
  v_new text := $replacement$'reaction_available',coalesce((
      SELECT r.reaction_available FROM gm_combat.combatant_reaction_states r
       WHERE r.room_id=v_room.id AND r.encounter_id=v_encounter.encounter_id
         AND r.actor_id=v_member::text
    ),false),
    'reaction_used',NOT coalesce((
      SELECT r.reaction_available FROM gm_combat.combatant_reaction_states r
       WHERE r.room_id=v_room.id AND r.encounter_id=v_encounter.encounter_id
         AND r.actor_id=v_member::text
    ),false),$replacement$;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_get_player_turn_state_v1(text,text)'::regprocedure
  );
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'COMBATANT_REACTION_PLAYER_READ_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_player_turn_state$;

COMMIT;
