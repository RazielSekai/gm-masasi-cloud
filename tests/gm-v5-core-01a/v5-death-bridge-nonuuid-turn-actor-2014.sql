-- The death-save event bridge must safely ignore stable NPC text IDs during turn advance.
BEGIN;

CREATE TEMP TABLE death_bridge_event_probe (
  event_id uuid NOT NULL,
  aggregate_id uuid NOT NULL,
  room_id uuid NOT NULL,
  event_type text NOT NULL,
  payload jsonb NOT NULL
) ON COMMIT DROP;

CREATE TRIGGER death_bridge_nonuuid_probe
AFTER INSERT ON pg_temp.death_bridge_event_probe
FOR EACH ROW EXECUTE FUNCTION gm_death2014.v5_domain_event_bridge_2014();

INSERT INTO pg_temp.death_bridge_event_probe(
  event_id,aggregate_id,room_id,event_type,payload
) VALUES (
  gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
  'combat.turn_advanced',
  jsonb_build_object('current_actor_id','npc:bandit','turn_id','npc-turn-001')
);

DO $assert$
BEGIN
  RAISE NOTICE 'PASS: non-UUID NPC turn actor IDs are ignored by the player-only death-save bridge.';
END
$assert$;

ROLLBACK;
