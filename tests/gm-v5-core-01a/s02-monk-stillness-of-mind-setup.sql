-- Disposable encounter setup for the Monk Stillness of Mind acceptance test.
-- INSERT-only seeding prevents the encounter-reactivation trigger from running.
BEGIN;
DO $setup$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_pc_two uuid:='16400000-0000-4000-8000-000000000002';
  v_source gm_combat.encounters%ROWTYPE;
  v_new_encounter uuid:=gen_random_uuid();
  v_state jsonb;
  v_order_index integer;
BEGIN
  SELECT * INTO v_source FROM gm_combat.encounters
   WHERE room_id=v_room
   ORDER BY updated_at DESC,created_at DESC,encounter_id LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STILLNESS_SETUP_SOURCE_ENCOUNTER_MISSING'; END IF;
  SELECT (entry.ordinality-1)::integer INTO v_order_index
    FROM jsonb_array_elements(v_source.initiative_state->'order')
         WITH ORDINALITY entry(value,ordinality)
   WHERE entry.value->>'actor_id'=v_pc_two::text;
  IF v_order_index IS NULL THEN RAISE EXCEPTION 'S02_MONK_STILLNESS_SETUP_MONK_NOT_IN_ROSTER'; END IF;
  v_state:=jsonb_set(coalesce(v_source.initiative_state,'{}'::jsonb),'{status}','"active"'::jsonb,true);
  v_state:=jsonb_set(v_state,'{current_actor_id}',to_jsonb(v_pc_two::text),true);
  v_state:=jsonb_set(v_state,'{turn_index}',to_jsonb(v_order_index),true);
  INSERT INTO gm_combat.encounters(
    encounter_id,room_id,world_id,campaign_id,status,revision,roster_snapshot,
    source_scene_revision,created_by,source_memory_revision,source_npc_selection_updated_at,
    initiative_state
  ) VALUES(
    v_new_encounter,v_room,v_source.world_id,v_source.campaign_id,'active',1,
    v_source.roster_snapshot,v_source.source_scene_revision,v_source.created_by,
    v_source.source_memory_revision,v_source.source_npc_selection_updated_at,v_state
  );
  INSERT INTO gm_combat.combatant_states(
    room_id,encounter_id,actor_id,actor_type,display_name,
    hit_points,maximum_hit_points,temporary_hit_points,armor_class,
    ability_scores,defenses,conditions,source_revision,state_revision,
    sheet_snapshot,resource_snapshot,movement_speed_ft,dodge_active
  )
  SELECT old.room_id,v_new_encounter,old.actor_id,old.actor_type,old.display_name,
    old.hit_points,old.maximum_hit_points,old.temporary_hit_points,old.armor_class,
    old.ability_scores,old.defenses,old.conditions,old.source_revision,1,
    old.sheet_snapshot,old.resource_snapshot,old.movement_speed_ft,old.dodge_active
  FROM gm_combat.combatant_states old
  WHERE old.room_id=v_room AND old.encounter_id=v_source.encounter_id;
  -- The encounter insert trigger seeds its one-row turn_economy entry.
  -- Confirm it exists; do not duplicate the encounter primary-key row.
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.turn_economy
     WHERE room_id=v_room AND encounter_id=v_new_encounter
  ) THEN
    RAISE EXCEPTION 'S02_MONK_STILLNESS_SETUP_TURN_ECONOMY_MISSING';
  END IF;
  RAISE NOTICE 'PASS: Stillness encounter clone uses a fresh ID and INSERT-only seeding.';
END;
$setup$;
ROLLBACK;
