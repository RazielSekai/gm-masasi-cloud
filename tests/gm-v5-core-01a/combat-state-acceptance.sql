-- V5 player/NPC combat-state seed and atomic effect-application acceptance.
-- Run after the mixed V4 + S-02 + V5 initiative migration and npc-initiative-receipts.sql.
DO $combat_state$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_gm uuid := '70000000-0000-4000-8000-000000000001';
  v_pc_one uuid := '16400000-0000-4000-8000-000000000001';
  v_pc_two uuid := '16400000-0000-4000-8000-000000000002';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_result jsonb;
  v_projection jsonb;
  v_duplicate jsonb;
  v_conflict jsonb;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_caught boolean;
  v_before_count integer;
BEGIN
  IF to_regclass('gm_combat.combatant_states') IS NULL
     OR to_regprocedure('public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'V5_COMBAT_STATE_RPC_SURFACE_MISSING';
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active';
  IF NOT FOUND OR v_encounter.initiative_state IS NULL THEN
    RAISE EXCEPTION 'V5_COMBAT_STATE_ACTIVE_ENCOUNTER_FIXTURE_MISSING';
  END IF;

  IF (SELECT count(*) FROM gm_combat.combatant_states WHERE encounter_id=v_encounter.encounter_id)<>4
     OR (SELECT count(*) FROM gm_combat.combatant_states WHERE encounter_id=v_encounter.encounter_id AND actor_type='player')<>2
     OR (SELECT count(*) FROM gm_combat.combatant_states WHERE encounter_id=v_encounter.encounter_id AND actor_type='npc')<>2 THEN
    RAISE EXCEPTION 'V5_COMBAT_STATE_SEED_ROSTER_MISMATCH';
  END IF;

  IF to_regprocedure('public.gm_v5_get_combatant_states_v1(uuid,uuid,uuid)') IS NULL
     OR NOT has_function_privilege('service_role',
       'public.gm_v5_get_combatant_states_v1(uuid,uuid,uuid)','EXECUTE')
     OR has_function_privilege('anon',
       'public.gm_v5_get_combatant_states_v1(uuid,uuid,uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'V5_COMBAT_STATE_READ_PRIVILEGE_BOUNDARY_INVALID';
  END IF;
  v_projection:=public.gm_v5_get_combatant_states_v1(v_room,v_encounter.encounter_id,v_gm);
  IF v_projection->>'status'<>'found'
     OR (v_projection->>'combatant_count')::integer<>4
     OR jsonb_array_length(v_projection->'combatants')<>4
     OR (SELECT count(*) FROM jsonb_array_elements(v_projection->'combatants') x(value)
          WHERE x.value->>'actor_type'='player')<>2
     OR (SELECT count(*) FROM jsonb_array_elements(v_projection->'combatants') x(value)
          WHERE x.value->>'actor_type'='npc')<>2 THEN
    RAISE EXCEPTION 'V5_COMBAT_STATE_READ_PROJECTION_INVALID: %',v_projection;
  END IF;
  IF public.gm_v5_get_combatant_states_v1(
       v_room,v_encounter.encounter_id,'90000000-0000-4000-8000-000000000009'
     )->>'status'<>'not_found' THEN
    RAISE EXCEPTION 'V5_COMBAT_STATE_READ_WRONG_GM_NOT_HIDDEN';
  END IF;

  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;
  IF v_state.hit_points<>10 OR v_state.maximum_hit_points<>10
     OR v_state.actor_type<>'player' OR v_state.armor_class<>14 THEN
    RAISE EXCEPTION 'V5_PC_COMBAT_STATE_SNAPSHOT_INVALID: %',row_to_json(v_state);
  END IF;

  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF v_state.hit_points<>10 OR v_state.maximum_hit_points<>10
     OR v_state.actor_type<>'player' OR v_state.armor_class<>16 THEN
    RAISE EXCEPTION 'V5_PC_SHIELD_COMBAT_STATE_SNAPSHOT_INVALID: %',row_to_json(v_state);
  END IF;
  
  -- Formula parity: medium/heavy armor, class/natural armor, and magic AC effects.
  IF gm_s02.character_armor_class_2014(jsonb_build_object(
      'class','Fighter','abilityScores',jsonb_build_object('dex',18),
      'inventoryState',jsonb_build_object('items',jsonb_build_array(
        jsonb_build_object('quantity',1,'equippedSlot','armor','snapshot',
          jsonb_build_object('category','armor','armorType','Orta','ac',14,'effects','{}'::jsonb))
      ))
    ))<>16 THEN RAISE EXCEPTION '2014_MEDIUM_ARMOR_DEX_CAP_INVALID'; END IF;

  IF gm_s02.character_armor_class_2014(jsonb_build_object(
      'class','Fighter','abilityScores',jsonb_build_object('dex',8),
      'inventoryState',jsonb_build_object('items',jsonb_build_array(
        jsonb_build_object('quantity',1,'equippedSlot','armor','snapshot',
          jsonb_build_object('category','armor','armorType','Ağır','ac',18,'effects','{}'::jsonb))
      ))
    ))<>18 THEN RAISE EXCEPTION '2014_HEAVY_ARMOR_AC_INVALID'; END IF;

  IF gm_s02.character_armor_class_2014(jsonb_build_object(
      'class','Barbarian','abilityScores',jsonb_build_object('dex',14,'con',16),
      'inventoryState',jsonb_build_object('items','[]'::jsonb)
    ))<>15 THEN RAISE EXCEPTION '2014_BARBARIAN_UNARMORED_DEFENSE_INVALID'; END IF;

  IF gm_s02.character_armor_class_2014(jsonb_build_object(
      'class','Monk','abilityScores',jsonb_build_object('dex',16,'wis',18),
      'inventoryState',jsonb_build_object('items',jsonb_build_array(
        jsonb_build_object('quantity',1,'equippedSlot','shield','snapshot',
          jsonb_build_object('category','shield','ac',2,'effects','{}'::jsonb))
      ))
    ))<>15 THEN RAISE EXCEPTION '2014_MONK_SHIELD_INTERACTION_INVALID'; END IF;

  IF gm_s02.character_armor_class_2014(jsonb_build_object(
      'class','Sorcerer','subclass','draconic','abilityScores',jsonb_build_object('dex',16),
      'inventoryState',jsonb_build_object('items','[]'::jsonb)
    ))<>16 THEN RAISE EXCEPTION '2014_DRACONIC_RESILIENCE_AC_INVALID'; END IF;

  IF gm_s02.character_armor_class_2014(jsonb_build_object(
      'race','Lizardfolk','abilityScores',jsonb_build_object('dex',16),
      'inventoryState',jsonb_build_object('items','[]'::jsonb)
    ))<>16 THEN RAISE EXCEPTION '2014_LIZARDFOLK_NATURAL_ARMOR_INVALID'; END IF;

  IF gm_s02.character_armor_class_2014(jsonb_build_object(
      'race','Tortle','abilityScores',jsonb_build_object('dex',8),
      'inventoryState',jsonb_build_object('items','[]'::jsonb)
    ))<>17 THEN RAISE EXCEPTION '2014_TORTLE_NATURAL_ARMOR_INVALID'; END IF;

  IF gm_s02.character_armor_class_2014(jsonb_build_object(
      'class','Fighter','fightingStyle','Defense','abilityScores',jsonb_build_object('dex',14),
      'inventoryState',jsonb_build_object('items',jsonb_build_array(
        jsonb_build_object('quantity',1,'equippedSlot','armor','snapshot',
          jsonb_build_object('category','armor','armorType','Hafif','ac',11,'effects','{}'::jsonb)),
        jsonb_build_object('quantity',1,'equippedSlot','neck','snapshot',
          jsonb_build_object('category','wondrous','effects',jsonb_build_object('acBonus',1,'statSet',jsonb_build_object('dex',18))))
      ))
    ))<>17 THEN RAISE EXCEPTION '2014_DEFENSE_STYLE_OR_MAGIC_AC_INVALID'; END IF;

  IF gm_s02.character_armor_class_2014(jsonb_build_object(
      'class','Wizard','abilityScores',jsonb_build_object('dex',10),
      'inventoryState',jsonb_build_object('items','[]'::jsonb,
        'activeEffects',jsonb_build_array(jsonb_build_object('effects',jsonb_build_object('acBonus',2))))
    ))<>12 THEN RAISE EXCEPTION '2014_ACTIVE_EFFECT_AC_INVALID'; END IF;

  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE encounter_id=v_encounter.encounter_id AND actor_id='npc:goblin-scout';
  IF v_state.hit_points<>7 OR v_state.maximum_hit_points<>7
     OR v_state.armor_class<>15 OR v_state.actor_type<>'npc' THEN
    RAISE EXCEPTION 'V5_NPC_COMBAT_STATE_SNAPSHOT_INVALID: %',row_to_json(v_state);
  END IF;

  -- Legacy character-save paths may not overwrite HP/conditions while an active
  -- V5 encounter owns that combatant.
  v_caught:=false;
  BEGIN
    UPDATE public.dnd_players
       SET character=jsonb_set(character,'{hp}','5'::jsonb,true)
     WHERE id=v_pc_one AND room_id=v_room;
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='V5_COMBAT_OWNER_REQUIRED_FOR_HP_AND_CONDITION_WRITES';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'V5_LEGACY_HP_WRITE_NOT_BLOCKED'; END IF;

  -- PC and NPC damage are committed in one Owner operation and one encounter revision.
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_gm,
    '62000000-0000-4000-8000-000000000001',
    '63000000-0000-4000-8000-000000000001',
    '64000000-0000-4000-8000-000000000001',
    'combat-effects:'||v_room::text||':one',
    'sha256:'||repeat('a',64),
    jsonb_build_array(
      jsonb_build_object('type','damage','target_actor_id',v_pc_one::text,
        'source_actor_id','npc:goblin-scout','amount',4,'damage_type','fire','magical',true),
      jsonb_build_object('type','damage','target_actor_id','npc:goblin-scout',
        'source_actor_id',v_pc_one::text,'amount',3,'damage_type','slashing','magical',false)
    )
  );
  IF v_result->>'status'<>'committed'
     OR (v_result->>'resulting_revision')::bigint<>v_encounter.revision+1
     OR jsonb_array_length(v_result->'committed_event_ids')<>2 THEN
    RAISE EXCEPTION 'V5_COMBAT_EFFECT_ATOMIC_COMMIT_FAILED: %',v_result;
  END IF;

  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text;
  IF v_state.hit_points<>6 THEN RAISE EXCEPTION 'V5_PC_DAMAGE_NOT_APPLIED'; END IF;
  IF (SELECT (character->>'hp')::integer FROM public.dnd_players WHERE id=v_pc_one)<>6 THEN
    RAISE EXCEPTION 'V5_PC_CANONICAL_HP_NOT_SYNCED';
  END IF;
  IF (SELECT (approved_sheet->>'hp')::integer FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_one)<>6
     OR (SELECT approved_revision FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_one)
        IS DISTINCT FROM (SELECT revision FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_one) THEN
    RAISE EXCEPTION 'V5_PC_S02_APPROVED_SHEET_NOT_SYNCED';
  END IF;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE encounter_id=v_encounter.encounter_id AND actor_id='npc:goblin-scout';
  IF v_state.hit_points<>4 THEN RAISE EXCEPTION 'V5_NPC_DAMAGE_NOT_APPLIED'; END IF;

  -- Same operation/digest replays its receipt and never applies damage twice.
  v_duplicate:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_gm,
    '62000000-0000-4000-8000-000000000001',
    '63000000-0000-4000-8000-000000000001',
    '64000000-0000-4000-8000-000000000002',
    'combat-effects:'||v_room::text||':one',
    'sha256:'||repeat('a',64),
    jsonb_build_array(
      jsonb_build_object('type','damage','target_actor_id',v_pc_one::text,
        'source_actor_id','npc:goblin-scout','amount',4,'damage_type','fire','magical',true),
      jsonb_build_object('type','damage','target_actor_id','npc:goblin-scout',
        'source_actor_id',v_pc_one::text,'amount',3,'damage_type','slashing','magical',false)
    )
  );
  IF v_duplicate->>'status'<>'duplicate'
     OR v_duplicate->>'result_id'<>v_result->>'result_id' THEN
    RAISE EXCEPTION 'V5_COMBAT_EFFECT_IDEMPOTENCY_REPLAY_FAILED';
  END IF;
  IF (SELECT hit_points FROM gm_combat.combatant_states WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text)<>6 THEN
    RAISE EXCEPTION 'V5_COMBAT_EFFECT_DUPLICATE_APPLIED_TWICE';
  END IF;

  -- A stale encounter revision fails before any state write.
  SELECT count(*) INTO v_before_count FROM gm_combat.domain_events WHERE operation_id='63000000-0000-4000-8000-000000000001';
  v_conflict:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_gm,
    '62000000-0000-4000-8000-000000000002',
    '63000000-0000-4000-8000-000000000002',
    '64000000-0000-4000-8000-000000000003',
    'combat-effects:'||v_room::text||':stale',
    'sha256:'||repeat('b',64),
    jsonb_build_array(jsonb_build_object('type','damage','target_actor_id',v_pc_one::text,
      'amount',9,'damage_type','force'))
  );
  IF v_conflict->>'status'<>'conflict'
     OR (SELECT count(*) FROM gm_combat.domain_events WHERE operation_id='63000000-0000-4000-8000-000000000002')<>0
     OR (SELECT hit_points FROM gm_combat.combatant_states WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_pc_one::text)<>6 THEN
    RAISE EXCEPTION 'V5_COMBAT_EFFECT_STALE_REVISION_NOT_REJECTED';
  END IF;

  -- Temporary HP follows 5e replacement (higher value only), then absorbs damage first.
  v_encounter.revision:=v_encounter.revision+1;
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_gm,
    '62000000-0000-4000-8000-000000000003',
    '63000000-0000-4000-8000-000000000003',
    '64000000-0000-4000-8000-000000000004',
    'combat-effects:'||v_room::text||':temp',
    'sha256:'||repeat('c',64),
    jsonb_build_array(
      jsonb_build_object('type','temporary_hp','target_actor_id',v_pc_two::text,'amount',5),
      jsonb_build_object('type','temporary_hp','target_actor_id',v_pc_two::text,'amount',3),
      jsonb_build_object('type','damage','target_actor_id',v_pc_two::text,'amount',7,'damage_type','force')
    )
  );
  IF v_result->>'status'<>'committed' THEN RAISE EXCEPTION 'V5_TEMP_HP_COMMIT_FAILED'; END IF;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF v_state.hit_points<>8 OR v_state.temporary_hit_points<>0 THEN
    RAISE EXCEPTION 'V5_TEMP_HP_ABSORPTION_INVALID: %',row_to_json(v_state);
  END IF;

  -- Healing is capped at maximum HP; condition add/remove is persisted to the PC snapshot.
  v_encounter.revision:=v_encounter.revision+1;
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_gm,
    '62000000-0000-4000-8000-000000000004',
    '63000000-0000-4000-8000-000000000004',
    '64000000-0000-4000-8000-000000000005',
    'combat-effects:'||v_room::text||':condition',
    'sha256:'||repeat('d',64),
    jsonb_build_array(
      jsonb_build_object('type','healing','target_actor_id',v_pc_two::text,'amount',99),
      jsonb_build_object('type','condition_add','target_actor_id',v_pc_two::text,'condition_id','frightened'),
      jsonb_build_object('type','condition_remove','target_actor_id',v_pc_two::text,'condition_id','frightened')
    )
  );
  IF v_result->>'status'<>'committed' THEN RAISE EXCEPTION 'V5_HEAL_CONDITION_COMMIT_FAILED'; END IF;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE encounter_id=v_encounter.encounter_id AND actor_id=v_pc_two::text;
  IF v_state.hit_points<>10 OR v_state.temporary_hit_points<>0
     OR jsonb_array_length(v_state.conditions)<>0
     OR (SELECT (character->>'hp')::integer FROM public.dnd_players WHERE id=v_pc_two)<>10
     OR (SELECT jsonb_array_length(character->'conditions') FROM public.dnd_players WHERE id=v_pc_two)<>0 THEN
    RAISE EXCEPTION 'V5_HEAL_OR_CONDITION_STATE_INVALID';
  END IF;

  -- Every committed effect has exactly one room event, outbox row and Owner receipt.
  IF (SELECT count(*) FROM gm_combat.owner_command_receipts
       WHERE operation_id IN (
         '63000000-0000-4000-8000-000000000001',
         '63000000-0000-4000-8000-000000000003',
         '63000000-0000-4000-8000-000000000004'
       ))<>3
     OR (SELECT count(*) FROM gm_combat.domain_events
       WHERE operation_id IN (
         '63000000-0000-4000-8000-000000000001',
         '63000000-0000-4000-8000-000000000003',
         '63000000-0000-4000-8000-000000000004'
       ))<>8
     OR (SELECT count(*) FROM gm_combat.transactional_outbox
       WHERE aggregate_id=v_encounter.encounter_id
         AND topic IN ('combat.damage.applied','combat.temporary_hp.applied',
           'combat.healing.applied','combat.condition_add.applied','combat.condition_remove.applied'))<>8 THEN
    RAISE EXCEPTION 'V5_COMBAT_EFFECT_EVENT_OUTBOX_RECEIPT_COUNTS_INVALID';
  END IF;
END;
$combat_state$;
