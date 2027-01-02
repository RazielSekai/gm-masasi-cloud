-- D&D 5e 2014 Monk Purity of Body acceptance.
-- Verify the private level gate and the real Combat Owner damage/condition path.
BEGIN;
DO $purity_test$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_pc_two uuid:='16400000-0000-4000-8000-000000000002';
  v_user_two uuid:='71000000-0000-4000-8000-000000000002';
  v_source gm_combat.encounters%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_new_encounter uuid:=gen_random_uuid();
  v_initiative jsonb;
  v_character jsonb;
  v_sheet_revision bigint;
  v_order_index integer;
  v_apply jsonb;
  v_hp integer;
  v_conditions jsonb;
BEGIN
  IF to_regprocedure('gm_combat.monk_purity_of_body_2014(jsonb)') IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_PURITY_HELPER_MISSING';
  END IF;
  IF has_function_privilege('anon','gm_combat.monk_purity_of_body_2014(jsonb)','EXECUTE')
     OR has_function_privilege('authenticated','gm_combat.monk_purity_of_body_2014(jsonb)','EXECUTE')
     OR has_function_privilege('service_role','gm_combat.monk_purity_of_body_2014(jsonb)','EXECUTE') THEN
    RAISE EXCEPTION 'S02_MONK_PURITY_HELPER_ACL_INVALID';
  END IF;

  IF NOT gm_combat.monk_purity_of_body_2014('{"class":"Monk","level":10}'::jsonb)
     OR NOT gm_combat.monk_purity_of_body_2014('{"class":"Keşiş","level":10}'::jsonb)
     OR NOT gm_combat.monk_purity_of_body_2014('{"class":"Monk","level":20}'::jsonb)
     OR gm_combat.monk_purity_of_body_2014('{"class":"Monk","level":9}'::jsonb)
     OR gm_combat.monk_purity_of_body_2014('{"class":"Rogue","level":10}'::jsonb)
     OR gm_combat.monk_purity_of_body_2014('{"class":"Monk","level":"10x"}'::jsonb)
     OR gm_combat.monk_purity_of_body_2014('null'::jsonb) THEN
    RAISE EXCEPTION 'S02_MONK_PURITY_CLASS_LEVEL_GATE_INVALID';
  END IF;

  SELECT * INTO v_source
    FROM gm_combat.encounters
   WHERE room_id=v_room
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_PURITY_SOURCE_ENCOUNTER_MISSING'; END IF;

  INSERT INTO auth.users(id) VALUES(v_user_two) ON CONFLICT(id) DO NOTHING;

  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)||jsonb_build_object(
       'class','Monk','level',10,'hp',30,'maxHp',30,'tempHp',0,
       'conditions','[]'::jsonb,
       'abilityScores',jsonb_build_object('str',10,'dex',16,'con',14,'int',10,'wis',16,'cha',10)
     )
   WHERE id=v_pc_two AND room_id=v_room AND role='player'
   RETURNING character INTO v_character;
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  IF v_character IS NULL THEN RAISE EXCEPTION 'S02_MONK_PURITY_PLAYER_FIXTURE_MISSING'; END IF;

  UPDATE gm_s02.bindings
     SET revision=revision+1,approved_revision=revision+1,approved_sheet=v_character
   WHERE room_id=v_room AND member_id=v_pc_two AND user_id=v_user_two
   RETURNING revision INTO v_sheet_revision;
  IF v_sheet_revision IS NULL THEN RAISE EXCEPTION 'S02_MONK_PURITY_BINDING_FIXTURE_MISSING'; END IF;

  SELECT (entry.ordinality-1)::integer INTO v_order_index
    FROM jsonb_array_elements(v_source.initiative_state->'order')
         WITH ORDINALITY entry(value,ordinality)
   WHERE entry.value->>'actor_id'=v_pc_two::text;
  IF v_order_index IS NULL THEN RAISE EXCEPTION 'S02_MONK_PURITY_MONK_NOT_IN_ROSTER'; END IF;

  v_initiative:=jsonb_set(
    coalesce(v_source.initiative_state,'{}'::jsonb),'{status}','"active"'::jsonb,true
  );
  v_initiative:=jsonb_set(v_initiative,'{current_actor_id}',to_jsonb(v_pc_two::text),true);
  v_initiative:=jsonb_set(v_initiative,'{turn_index}',to_jsonb(v_order_index),true);

  INSERT INTO gm_combat.encounters(
    encounter_id,room_id,world_id,campaign_id,status,revision,roster_snapshot,
    source_scene_revision,created_by,source_memory_revision,
    source_npc_selection_updated_at,initiative_state
  ) VALUES (
    v_new_encounter,v_room,v_source.world_id,v_source.campaign_id,'active',1,
    v_source.roster_snapshot,v_source.source_scene_revision,v_source.created_by,
    v_source.source_memory_revision,v_source.source_npc_selection_updated_at,v_initiative
  ) RETURNING * INTO v_encounter;

  INSERT INTO gm_combat.combatant_states(
    room_id,encounter_id,actor_id,actor_type,display_name,
    hit_points,maximum_hit_points,temporary_hit_points,armor_class,
    ability_scores,defenses,conditions,source_revision,state_revision,
    sheet_snapshot,resource_snapshot,movement_speed_ft,dodge_active
  )
  SELECT old.room_id,v_new_encounter,old.actor_id,old.actor_type,old.display_name,
    CASE WHEN old.actor_id=v_pc_two::text THEN 30 ELSE old.hit_points END,
    CASE WHEN old.actor_id=v_pc_two::text THEN 30 ELSE old.maximum_hit_points END,
    CASE WHEN old.actor_id=v_pc_two::text THEN 0 ELSE old.temporary_hit_points END,
    old.armor_class,
    CASE WHEN old.actor_id=v_pc_two::text THEN v_character->'abilityScores' ELSE old.ability_scores END,
    CASE WHEN old.actor_id=v_pc_two::text THEN '{}'::jsonb ELSE old.defenses END,
    CASE WHEN old.actor_id=v_pc_two::text THEN '[]'::jsonb ELSE old.conditions END,
    CASE WHEN old.actor_id=v_pc_two::text THEN v_sheet_revision ELSE old.source_revision END,
    old.state_revision+1,
    CASE WHEN old.actor_id=v_pc_two::text THEN v_character ELSE old.sheet_snapshot END,
    old.resource_snapshot,
    old.movement_speed_ft,
    CASE WHEN old.actor_id=v_pc_two::text THEN false ELSE old.dodge_active END
  FROM gm_combat.combatant_states old
  WHERE old.room_id=v_room AND old.encounter_id=v_source.encounter_id;

  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.combatant_states
     WHERE room_id=v_room AND encounter_id=v_new_encounter
       AND actor_id=v_pc_two::text AND actor_type='player'
  ) THEN RAISE EXCEPTION 'S02_MONK_PURITY_COMBATANT_CLONE_MISSING'; END IF;

  -- The encounter insert trigger owns the unique turn_economy row.
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.turn_economy
     WHERE room_id=v_room AND encounter_id=v_new_encounter
  ) THEN RAISE EXCEPTION 'S02_MONK_PURITY_TURN_ECONOMY_MISSING'; END IF;

  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_apply:=public.gm_v5_apply_combat_effects_v1(
    v_room,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_encounter.created_by,
    'd2100000-0000-4000-8000-000000000001',
    'd2100000-0000-4000-8000-000000000002',
    'd2100000-0000-4000-8000-000000000003',
    'monk-purity-body-2014-001','sha256:'||repeat('d',64),
    jsonb_build_array(
      jsonb_build_object(
        'type','damage','target_actor_id',v_pc_two::text,
        'amount',13,'damage_type','poison'
      ),
      jsonb_build_object(
        'type','damage','target_actor_id',v_pc_two::text,
        'amount',4,'damage_type','acid'
      ),
      jsonb_build_object(
        'type','condition_add','target_actor_id',v_pc_two::text,
        'condition_id','poisoned','applied_by','poison:toxic-blade'
      ),
      jsonb_build_object(
        'type','condition_add','target_actor_id',v_pc_two::text,
        'condition_id','blinded','applied_by','disease:sewer-fever'
      ),
      jsonb_build_object(
        'type','condition_add','target_actor_id',v_pc_two::text,
        'condition_id','frightened','applied_by','spell:frightful-presence'
      )
    )
  );

  IF v_apply->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_MONK_PURITY_COMBAT_OWNER_REJECTED: %',v_apply;
  END IF;

  SELECT hit_points,conditions INTO v_hp,v_conditions
    FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_new_encounter AND actor_id=v_pc_two::text;

  IF v_hp<>26
     OR jsonb_array_length(v_conditions)<>1
     OR v_conditions->0->>'condition_id'<>'frightened' THEN
    RAISE EXCEPTION 'S02_MONK_PURITY_OWNER_EFFECTS_INVALID: hp %, conditions %',v_hp,v_conditions;
  END IF;

  IF v_apply->'receipt'->'effects'->0->>'immune'<>'true'
     OR v_apply->'receipt'->'effects'->0->>'final_damage'<>'0'
     OR v_apply->'receipt'->'effects'->1->>'final_damage'<>'4'
     OR v_apply->'receipt'->'effects'->2->>'immune'<>'true'
     OR v_apply->'receipt'->'effects'->3->>'immune'<>'true'
     OR v_apply->'receipt'->'effects'->4->>'added'<>'true' THEN
    RAISE EXCEPTION 'S02_MONK_PURITY_OWNER_RECEIPT_INVALID: %',v_apply->'receipt'->'effects';
  END IF;

  IF (SELECT (character->>'hp')::integer
        FROM public.dnd_players WHERE id=v_pc_two AND room_id=v_room)<>26
     OR (SELECT approved_sheet->'conditions'
           FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_pc_two)
        IS DISTINCT FROM v_conditions THEN
    RAISE EXCEPTION 'S02_MONK_PURITY_PLAYER_OR_APPROVAL_SYNC_INVALID';
  END IF;

  RAISE NOTICE 'PASS: level-10 Monk gains Poison damage, Poisoned condition and disease-origin immunity; acid damage and non-disease conditions remain effective through Combat Owner.';
END;
$purity_test$;
ROLLBACK;
