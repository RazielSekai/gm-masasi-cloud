-- Test-only bootstrap for gm_combat.combatant_reaction_states.
-- The production migration also patches a legacy player-read RPC that is not
-- part of this minimal PostgreSQL fixture; this file reproduces the persisted
-- encounter-scoped reaction contract used by Cutting Words.
BEGIN;

CREATE TABLE IF NOT EXISTS gm_combat.combatant_reaction_states (
  room_id uuid NOT NULL,
  encounter_id uuid NOT NULL,
  actor_id text NOT NULL CHECK (length(actor_id) BETWEEN 1 AND 100),
  actor_type text NOT NULL CHECK (actor_type IN ('player','npc')),
  reaction_available boolean NOT NULL DEFAULT true,
  last_spent_at timestamptz,
  last_refreshed_round integer NOT NULL DEFAULT 1 CHECK (last_refreshed_round>=1),
  last_refreshed_turn_index integer NOT NULL DEFAULT 0 CHECK (last_refreshed_turn_index>=0),
  revision bigint NOT NULL DEFAULT 1 CHECK (revision>=1),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(encounter_id,actor_id),
  CONSTRAINT bard_test_reaction_state_combatant_fk
    FOREIGN KEY(room_id,encounter_id,actor_id)
    REFERENCES gm_combat.combatant_states(room_id,encounter_id,actor_id)
    ON DELETE CASCADE
);
ALTER TABLE gm_combat.combatant_reaction_states OWNER TO postgres;
ALTER TABLE gm_combat.combatant_reaction_states ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.combatant_reaction_states
  FROM PUBLIC,anon,authenticated,service_role;

INSERT INTO gm_combat.combatant_reaction_states(
  room_id,encounter_id,actor_id,actor_type,reaction_available,
  last_refreshed_round,last_refreshed_turn_index
)
SELECT c.room_id,c.encounter_id,c.actor_id,c.actor_type,true,
       greatest(coalesce(nullif(e.initiative_state->>'round','')::integer,1),1),
       greatest(coalesce(nullif(e.initiative_state->>'turn_index','')::integer,0),0)
  FROM gm_combat.combatant_states c
  JOIN gm_combat.encounters e
    ON e.room_id=c.room_id AND e.encounter_id=c.encounter_id
 WHERE e.status IN ('active','paused')
ON CONFLICT(encounter_id,actor_id) DO NOTHING;

COMMIT;
