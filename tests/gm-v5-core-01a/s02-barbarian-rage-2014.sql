-- D&D 5e 2014 Barbarian Rage: S-02 receipt, Combat Owner state, resistance,
-- one-minute/turn lifecycle, long-rest-only resource reset and heavy armour.
DO $barbarian_rage$
DECLARE
  v_room uuid := '16000000-0000-4000-8000-000000000001';
  v_player_one uuid := '16400000-0000-4000-8000-000000000001';
  v_gm uuid := '70000000-0000-4000-8000-000000000001';
  v_player_two uuid := '16400000-0000-4000-8000-000000000002';
  v_user_one uuid := '71000000-0000-4000-8000-000000000001';
  v_user_two uuid := '71000000-0000-4000-8000-000000000002';
  v_world uuid;
  v_campaign uuid;
  v_encounter uuid;
  v_revision bigint;
  v_sheet_revision bigint;
  v_character jsonb;
  v_display_name text;
  v_turn_id uuid;
  v_turn_revision bigint;
  v_reckless jsonb;
  v_reckless_retry jsonb;
  v_reckless_reuse jsonb;
  v_reckless_request uuid := 'b5000000-0000-4000-8000-000000000001';
  v_room_turn integer;
  v_roll jsonb;
  v_apply jsonb;
  v_duplicate jsonb;
  v_check jsonb;
  v_attack jsonb;
  v_attempt integer;
  v_seed integer;
  v_seed_slot integer;
  v_binding_rows integer;
  v_binding_revision bigint;
  v_approved_revision bigint;
  v_goblin text := 'npc:goblin';
  v_marker text;
  v_resource integer;
  v_hp_before integer;
  v_hp_after integer;
  v_receipt uuid;
  v_end_receipt uuid;
  v_long_rest_id text := 'barbarian-rage-rest-long-001';
BEGIN
  IF to_regprocedure('public.s02_roll_gm_barbarian_rage_v1(text,text,text)') IS NULL
     OR to_regprocedure('public.gm_v5_apply_s02_barbarian_rage_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)') IS NULL
     OR to_regclass('gm_s02.barbarian_rage_receipts') IS NULL THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_RPC_SURFACE_MISSING';
  END IF;

  SELECT world_id,campaign_id INTO v_world,v_campaign
    FROM gm_runtime.room_scopes WHERE room_id=v_room;
  SELECT encounter_id,revision INTO v_encounter,v_revision
    FROM gm_combat.encounters
   WHERE room_id=v_room ORDER BY created_at DESC LIMIT 1;
  IF v_world IS NULL OR v_campaign IS NULL OR v_encounter IS NULL THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_FIXTURE_SCOPE_MISSING';
  END IF;

  -- The preceding Second Wind test deliberately ends its encounter after the
  -- rest acceptance. Create a fresh, already-active synthetic encounter for
  -- Rage rather than reopening an ended encounter and tripping the seed guard.
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(
         jsonb_set(
           jsonb_set(coalesce(character,'{}'::jsonb),'{class}','"Barbarian"'::jsonb,true),
           '{level}','1'::jsonb,true
         ),
         '{inventoryState}',jsonb_build_object('items','[]'::jsonb),true
       ),
       '{spellcasting}',jsonb_build_object('concentration','hex','concentrationStartedAt','before_rage'),true
     )
   WHERE id=v_player_two AND room_id=v_room AND role='player';

  -- The shared fixture may carry Fighter's old heavy-armor proficiency.
  -- Barbarian is proficient with light/medium armor and shields, not heavy armor.
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(coalesce(character,'{}'::jsonb),'{armorProficiencies}','[]'::jsonb,true),
       '{classArmorProficiencies}','[]'::jsonb,true
     )
   WHERE id=v_player_two AND room_id=v_room AND role='player';

  UPDATE gm_s02.bindings
     SET approved_sheet=jsonb_set(
       jsonb_set(
         jsonb_set(
           jsonb_set(coalesce(approved_sheet,'{}'::jsonb),'{class}','"Barbarian"'::jsonb,true),
           '{level}','2'::jsonb,true
         ),
         '{inventoryState}',jsonb_build_object('items','[]'::jsonb),true
       ),
       '{spellcasting}',jsonb_build_object('concentration','hex','concentrationStartedAt','before_rage'),true
     )
   WHERE room_id=v_room AND member_id=v_player_two;

  -- Reset the shared fixture's prior Fighter/multiclass Hit Die projection.
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(
         jsonb_set(coalesce(character,'{}'::jsonb),'{hitDie}','12'::jsonb,true),
         '{hitDice}','{"d12":1}'::jsonb,true
       ),
       '{hitDiceSpent}','0'::jsonb,true
     )
   WHERE id=v_player_two AND room_id=v_room AND role='player';
  UPDATE gm_s02.bindings AS binding
     SET approved_sheet=player.character,
         approved_revision=binding.revision
    FROM public.dnd_players AS player
   WHERE binding.room_id=v_room AND binding.member_id=v_player_two
     AND player.id=v_player_two AND player.room_id=v_room;

  SELECT revision,approved_sheet INTO v_sheet_revision,v_character
    FROM gm_s02.bindings
   WHERE room_id=v_room AND member_id=v_player_two
     AND approved_sheet IS NOT NULL AND approved_revision=revision;
  IF v_sheet_revision IS NULL THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_APPROVED_PLAYER_MISSING';
  END IF;
  SELECT display_name INTO v_display_name FROM public.dnd_players
   WHERE id=v_player_two AND room_id=v_room AND role='player';

  -- This fixture may be reused after other CORE-01A acceptance slices.
  -- Close any prior synthetic encounter in this room before creating its own.
  UPDATE gm_combat.encounters
     SET status='ended',updated_at=clock_timestamp()
   WHERE room_id=v_room AND status IN ('collecting_initiative','active','paused');

  v_encounter:=gen_random_uuid();
  INSERT INTO gm_combat.encounters(
    encounter_id,room_id,world_id,campaign_id,status,revision,
    roster_snapshot,created_by,initiative_state
  ) VALUES (
    v_encounter,v_room,v_world,v_campaign,'active',1,
    jsonb_build_object(
      'players',jsonb_build_array(jsonb_build_object('actor_id',v_player_two::text)),
      'npcs','[]'::jsonb
    ),
    v_gm,
    jsonb_build_object(
      'status','active','round',2,'turn_index',0,
      'current_actor_id',v_player_two::text,
      'order',jsonb_build_array(jsonb_build_object(
        'actor_id',v_player_two::text,'actor_type','player',
        'display_name',coalesce(v_display_name,'Barbar Test Player'),
        'initiative_roll',12,'initiative_modifier',0,'initiative_total',12
      ))
    )
  );

  INSERT INTO gm_combat.combatant_states(
    room_id,encounter_id,actor_id,actor_type,display_name,
    hit_points,maximum_hit_points,temporary_hit_points,armor_class,
    ability_scores,conditions,source_revision,state_revision,
    sheet_snapshot,resource_snapshot
  )
  SELECT
    player.room_id,v_encounter,player.id::text,'player',
    coalesce(nullif(player.display_name,''),'Barbar Test Player'),
    coalesce(nullif(player.character->>'hp','')::integer,10),
    coalesce(nullif(player.character->>'maxHp','')::integer,10),
    coalesce(nullif(player.character->>'tempHp','')::integer,0),
    coalesce(nullif(player.character->>'ac','')::integer,10),
    v_character->'abilityScores',
    CASE WHEN jsonb_typeof(player.character->'conditions')='array'
      THEN player.character->'conditions' ELSE '[]'::jsonb END,
    v_sheet_revision,1,v_character,
    jsonb_build_object(
      'spellcasting',coalesce(player.character->'spellcasting','{}'::jsonb),
      'inventoryState',coalesce(player.character->'inventoryState','{}'::jsonb)
    )
  FROM public.dnd_players player
  WHERE player.id=v_player_two AND player.room_id=v_room AND player.role='player';

  UPDATE gm_combat.turn_economy
     SET turn_id='b1000000-0000-4000-8000-000000000001',
         actor_id=v_player_two::text,
         round_no=2,
         bonus_action_used=false,
         action_used=false,
         reaction_used=false,
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  SELECT turn_id INTO v_turn_id FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;


  SELECT revision INTO v_revision FROM gm_combat.encounters
   WHERE room_id=v_room AND encounter_id=v_encounter;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);

  IF to_regprocedure('public.s02_barbarian_reckless_attack_v1(text,text,uuid,bigint,bigint)') IS NOT NULL THEN
  -- Only this feature's synthetic check uses a level-2 Barbarian; restore the
  -- level-1 Hit Die fixture immediately after the check.
  UPDATE gm_s02.bindings
     SET approved_sheet=jsonb_set(coalesce(approved_sheet,'{}'::jsonb),'{level}','2'::jsonb,true)
   WHERE room_id=v_room AND member_id=v_player_two;
  -- Reckless Attack is a free, once-per-turn declaration before the first attack.
  SELECT revision INTO v_turn_revision FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  -- A non-attack Action may be used before the first attack; Reckless is
  -- still available as long as no weapon attack has been made this turn.
  UPDATE gm_combat.turn_economy
     SET action_used=true,attack_action_attacks_total=1,
         attack_action_attacks_remaining=0,
         attack_action_weapon_instance_ids=ARRAY[]::text[]
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  SELECT revision INTO v_turn_revision FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  v_reckless:=public.s02_barbarian_reckless_attack_v1(
    'GME2E16','fixture-invite-16',v_reckless_request,v_revision,v_turn_revision
  );
  IF v_reckless->>'status'<>'committed'
     OR v_reckless->>'feature_key'<>'barbarian_reckless_attack'
     OR v_reckless->>'turn_id'<>v_turn_id::text
     OR v_reckless->>'resource_spent'<>'false'
     OR v_reckless->>'action_used'<>'true'
     OR v_reckless->>'bonus_action_used'<>'false' THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RECKLESS_ATTACK_DECLARATION_FAILED: %',v_reckless;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.combatant_states
     WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text
       AND resource_snapshot #>> '{barbarian_reckless_attack,active}'='true'
       AND resource_snapshot #>> '{barbarian_reckless_attack,turn_id}'=v_turn_id::text
  ) THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RECKLESS_ATTACK_STATE_NOT_COMMITTED';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.turn_economy
     WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text
       AND action_used=true AND bonus_action_used=false
  ) THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RECKLESS_ATTACK_CONSUMED_TURN_RESOURCE';
  END IF;
  v_reckless_retry:=public.s02_barbarian_reckless_attack_v1(
    'GME2E16','fixture-invite-16',v_reckless_request,v_revision,
    (SELECT revision FROM gm_combat.turn_economy
      WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text)
  );
  IF v_reckless_retry->>'status'<>'duplicate' THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RECKLESS_ATTACK_REPLAY_NOT_IDEMPOTENT: %',v_reckless_retry;
  END IF;
  v_reckless_reuse:=public.s02_barbarian_reckless_attack_v1(
    'GME2E16','fixture-invite-16',
    'b5000000-0000-4000-8000-000000000002',
    v_revision,
    (SELECT revision FROM gm_combat.turn_economy
      WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text)
  );
  IF v_reckless_reuse->>'status'<>'rejected'
     OR v_reckless_reuse->>'error_code'<>'S02_BARBARIAN_RECKLESS_ATTACK_ALREADY_USED' THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RECKLESS_ATTACK_SECOND_DECLARATION_ACCEPTED: %',v_reckless_reuse;
  END IF;

  -- Once the first attack receipt has been committed, the option is no longer available.
  UPDATE gm_combat.turn_economy
     SET attack_action_attacks_total=1,attack_action_attacks_remaining=0,
         attack_action_weapon_instance_ids=ARRAY['fixture-weapon'],
         action_used=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  v_reckless_reuse:=public.s02_barbarian_reckless_attack_v1(
    'GME2E16','fixture-invite-16',
    'b5000000-0000-4000-8000-000000000003',
    v_revision,
    (SELECT revision FROM gm_combat.turn_economy
      WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text)
  );
  IF v_reckless_reuse->>'status'<>'rejected'
     OR v_reckless_reuse->>'error_code'<>'S02_BARBARIAN_RECKLESS_ATTACK_FIRST_ATTACK_ALREADY_MADE' THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RECKLESS_ATTACK_AFTER_ATTACK_ACCEPTED: %',v_reckless_reuse;
  END IF;
  UPDATE gm_combat.turn_economy
     SET action_used=false,attack_action_attacks_total=1,
         attack_action_attacks_remaining=0,attack_action_weapon_instance_ids=ARRAY[]::text[],
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  IF gm_s02.reckless_attack_roll_mode_2014('normal',true)<>'advantage'
     OR gm_s02.reckless_attack_roll_mode_2014('disadvantage',true)<>'normal'
     OR gm_s02.reckless_attack_roll_mode_2014('advantage',true)<>'advantage'
     OR gm_s02.reckless_attack_roll_mode_2014('disadvantage',false)<>'disadvantage' THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RECKLESS_ATTACK_ADVANTAGE_CANCELLATION_INVALID';
  END IF;
  IF position('attack_action_made' IN pg_get_functiondef(
       'public.s02_get_player_turn_state_v1(text,text)'::regprocedure))=0
     OR position('reckless_attack_roll_mode_2014' IN pg_get_functiondef(
       'public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure))=0
     OR position('reckless_attack_roll_mode_2014' IN pg_get_functiondef(
       'public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure))=0
     OR position('reckless_attack_roll_mode_2014' IN pg_get_functiondef(
       'public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)'::regprocedure))=0 THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RECKLESS_ATTACK_ATTACK_ROLLS_NOT_PATCHED';
  END IF;

  -- The drawback survives intervening combatants and ends only when this
  -- Barbarian's own next turn begins.
  UPDATE gm_combat.turn_economy
     SET actor_id=v_goblin,turn_id='c1000000-0000-4000-8000-000000000002',
         round_no=2,turn_index=1,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.combatant_states
     WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text
       AND resource_snapshot #>> '{barbarian_reckless_attack,active}'='true'
  ) THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RECKLESS_ATTACK_CLEARED_DURING_INTERVENING_TURN';
  END IF;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_player_two::text,turn_id='c1000000-0000-4000-8000-000000000003',
         round_no=3,turn_index=0,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  v_turn_id:='c1000000-0000-4000-8000-000000000003';
  IF EXISTS (
    SELECT 1 FROM gm_combat.combatant_states
     WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text
       AND resource_snapshot #>> '{barbarian_reckless_attack,active}'='true'
  ) THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RECKLESS_ATTACK_NOT_CLEARED_ON_OWN_TURN';
  END IF;
  -- Restore the original synthetic Rage test turn after the independent
  -- Reckless Attack turn-lifecycle assertions.
  UPDATE gm_combat.turn_economy
     SET actor_id=v_player_two::text,turn_id='b1000000-0000-4000-8000-000000000001',
         round_no=2,turn_index=0,action_used=false,bonus_action_used=false,
         attack_action_attacks_total=1,attack_action_attacks_remaining=0,
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  v_turn_id:='b1000000-0000-4000-8000-000000000001';
  END IF;

  UPDATE gm_s02.bindings
     SET approved_sheet=jsonb_set(coalesce(approved_sheet,'{}'::jsonb),'{level}','1'::jsonb,true)
   WHERE room_id=v_room AND member_id=v_player_two;

  -- A spent bonus action prevents an S-02 Rage receipt.
  UPDATE gm_combat.turn_economy SET bonus_action_used=true
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  BEGIN
    PERFORM public.s02_roll_gm_barbarian_rage_v1('GME2E16','fixture-invite-16','start');
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_SPENT_BONUS_ACTION_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM<>'S02_BARBARIAN_RAGE_BONUS_ACTION_ALREADY_USED' THEN RAISE; END IF;
  END;
  UPDATE gm_combat.turn_economy SET bonus_action_used=false
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;

  -- An incapacitated Barbarian cannot enter Rage.
  UPDATE gm_combat.combatant_states
     SET conditions=jsonb_build_array(jsonb_build_object('condition_id','unconscious'))
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  BEGIN
    PERFORM public.s02_roll_gm_barbarian_rage_v1('GME2E16','fixture-invite-16','start');
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_INCAPACITATED_ACTOR_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM<>'S02_BARBARIAN_RAGE_ACTOR_CANNOT_ACT' THEN RAISE; END IF;
  END;
  UPDATE gm_combat.combatant_states SET conditions='[]'::jsonb
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;

  -- S-02 creates a use pool and authoritative, immutable feature receipt.
  v_roll:=public.s02_roll_gm_barbarian_rage_v1('GME2E16','fixture-invite-16','start');
  IF v_roll->>'status'<>'ready'
     OR v_roll->'result'->>'feature_key'<>'barbarian_rage'
     OR v_roll->'result'->>'action'<>'start'
     OR (v_roll->'result'->>'maximum_uses')::integer<>2
     OR (v_roll->'result'->>'damage_bonus')::integer<>2
     OR v_roll->'result'->>'heavy_armor_worn'<>'false'
     OR v_roll->'result'->>'turn_id'<>v_turn_id::text THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_START_RECEIPT_INVALID: %',v_roll;
  END IF;
  v_receipt:=(v_roll->>'receipt_id')::uuid;

  -- Combat Owner atomically spends the use, bonus action and activates Rage.
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_apply:=public.gm_v5_apply_s02_barbarian_rage_receipt_v1(
    v_room,v_world,v_campaign,v_encounter,v_revision,
    v_user_two,v_player_two,
    'b2000000-0000-4000-8000-000000000001',
    'b3000000-0000-4000-8000-000000000001',
    'b4000000-0000-4000-8000-000000000001',
    'barbarian-rage-start:'||v_receipt::text,
    'sha256:'||repeat('a',64),
    v_receipt
  );
  IF v_apply->>'status'<>'committed'
     OR v_apply->>'feature_key'<>'barbarian_rage'
     OR v_apply->>'active'<>'true'
     OR v_apply->>'benefits_active'<>'true'
     OR (v_apply->>'uses_remaining')::integer<>1
     OR (v_apply->>'damage_bonus')::integer<>2 THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_START_NOT_COMMITTED: %',v_apply;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.turn_economy
     WHERE room_id=v_room AND encounter_id=v_encounter
       AND actor_id=v_player_two::text AND turn_id=v_turn_id AND bonus_action_used
  ) THEN RAISE EXCEPTION 'V5_BARBARIAN_RAGE_BONUS_ACTION_NOT_CONSUMED'; END IF;
  IF coalesce((SELECT resource_snapshot #>> '{barbarian_rage,active}'
        FROM gm_combat.combatant_states
       WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text),'false')<>'true' THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_STATE_NOT_ACTIVE';
  END IF;
  IF (SELECT uses_remaining FROM gm_s02.class_feature_resources
       WHERE room_id=v_room AND member_id=v_player_two AND feature_key='barbarian_rage')<>1 THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_USE_NOT_CONSUMED';
  END IF;
  IF (SELECT character->'spellcasting'->>'concentration'
        FROM public.dnd_players WHERE id=v_player_two) IS NOT NULL
     OR (SELECT resource_snapshot #>> '{spellcasting,concentration}'
        FROM gm_combat.combatant_states
        WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text) IS NOT NULL THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_DID_NOT_END_EXISTING_CONCENTRATION';
  END IF;

  -- A Strength saving throw requested by the GM gets two d20s while Rage
  -- benefits are active; the result is still issued by the canonical S-02 core.
  SELECT turn_no INTO v_room_turn FROM public.dnd_rooms WHERE id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_turn-1,NULL,'gm',
    '[[ZAR_ISTEGI:'||v_player_two::text||':str:15:kurtarma]]','party');
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  v_check:=public.s02_roll_gm_request('GME2E16','fixture-invite-16','str','check',0);
  IF v_check->'result'->>'mode'<>'advantage'
     OR v_check->'result'->>'rage_strength_advantage'<>'true'
     OR jsonb_array_length(v_check->'result'->'dice')<>2 THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_STRENGTH_SAVE_ADVANTAGE_FAILED: %',v_check;
  END IF;
  PERFORM set_config('request.jwt.claim.role','service_role',true);


  -- Replaying the same signed owner command cannot consume another use.
  v_revision:=(SELECT revision FROM gm_combat.encounters WHERE encounter_id=v_encounter);
  v_duplicate:=public.gm_v5_apply_s02_barbarian_rage_receipt_v1(
    v_room,v_world,v_campaign,v_encounter,v_revision,
    v_user_two,v_player_two,
    'b2000000-0000-4000-8000-000000000001',
    'b3000000-0000-4000-8000-000000000001',
    'b4000000-0000-4000-8000-000000000001',
    'barbarian-rage-start:'||v_receipt::text,
    'sha256:'||repeat('a',64),
    v_receipt
  );
  IF v_duplicate->>'status'<>'duplicate'
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room AND member_id=v_player_two AND feature_key='barbarian_rage')<>1 THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_REPLAY_NOT_IDEMPOTENT: %',v_duplicate;
  END IF;

  -- The Rage damage bonus is exercised through the real S-02 weapon attack.
  -- Equip a Strength-based melee Battleaxe and map a hostile target token.
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(
         jsonb_set(coalesce(character,'{}'::jsonb),'{abilityScores}',
           jsonb_build_object('str',16,'dex',14,'con',14,'int',8,'wis',10,'cha',10),true),
         '{weaponProficiencies}',jsonb_build_array('Battleaxe'),true
       ),
       '{inventoryState}',jsonb_build_object(
         'version',1,'weaponMode','melee',
         'items',jsonb_build_array(jsonb_build_object(
           'instanceId','barbarian-battleaxe-001','catalogId','phb:battleaxe',
           'name','Battleaxe','quantity',1,'equippedSlot','mainHand',
           'twoHanded',false,'attuned',false,
           'snapshot',jsonb_build_object(
             'id','phb:battleaxe','name','Battleaxe','category','weapon',
             'weaponKindCode','M','damage','1d8','damageType','S',
             'properties',jsonb_build_array('V'),'magical',false,
             'effects',jsonb_build_object()
           ),
           'appliedEffects',jsonb_build_object()
         ))
       ),true
     )
   WHERE id=v_player_two AND room_id=v_room AND role='player';
  UPDATE gm_s02.bindings
     SET approved_sheet=jsonb_set(
       jsonb_set(
         jsonb_set(coalesce(approved_sheet,'{}'::jsonb),'{abilityScores}',
           jsonb_build_object('str',16,'dex',14,'con',14,'int',8,'wis',10,'cha',10),true),
         '{weaponProficiencies}',jsonb_build_array('Battleaxe'),true
       ),
       '{inventoryState}',jsonb_build_object(
         'version',1,'weaponMode','melee',
         'items',jsonb_build_array(jsonb_build_object(
           'instanceId','barbarian-battleaxe-001','catalogId','phb:battleaxe',
           'name','Battleaxe','quantity',1,'equippedSlot','mainHand',
           'twoHanded',false,'attuned',false,
           'snapshot',jsonb_build_object(
             'id','phb:battleaxe','name','Battleaxe','category','weapon',
             'weaponKindCode','M','damage','1d8','damageType','S',
             'properties',jsonb_build_array('V'),'magical',false,
             'effects',jsonb_build_object()
           ),
           'appliedEffects',jsonb_build_object()
         ))
       ),true
     )
   WHERE room_id=v_room AND member_id=v_player_two;
  GET DIAGNOSTICS v_binding_rows=ROW_COUNT;
  SELECT revision,approved_revision INTO v_binding_revision,v_approved_revision
    FROM gm_s02.bindings
   WHERE room_id=v_room AND member_id=v_player_two;
  IF v_binding_rows<>1 OR v_binding_revision IS DISTINCT FROM v_approved_revision THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_ATTACK_APPROVED_SHEET_FIXTURE_INVALID: rows=% revision=% approved=%',
      v_binding_rows,v_binding_revision,v_approved_revision;
  END IF;
  UPDATE gm_s02.class_feature_resources
     SET source_revision=v_binding_revision,updated_at=clock_timestamp()
   WHERE room_id=v_room AND member_id=v_player_two AND feature_key='barbarian_rage';
  UPDATE gm_combat.combatant_states
     SET source_revision=v_binding_revision,
         ability_scores=jsonb_build_object('str',16,'dex',14,'con',14,'int',8,'wis',10,'cha',10),
         sheet_snapshot=jsonb_set(
           jsonb_set(coalesce(sheet_snapshot,'{}'::jsonb),'{abilityScores}',
             jsonb_build_object('str',16,'dex',14,'con',14,'int',8,'wis',10,'cha',10),true),
           '{weaponProficiencies}',jsonb_build_array('Battleaxe'),true
         ),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;

  INSERT INTO gm_combat.combatant_states(
    room_id,encounter_id,actor_id,actor_type,display_name,
    hit_points,maximum_hit_points,temporary_hit_points,armor_class,
    ability_scores,conditions,source_revision,state_revision,
    sheet_snapshot,resource_snapshot
  ) VALUES (
    v_room,v_encounter,v_goblin,'npc','Goblin Rage Target',
    100,100,0,1,
    jsonb_build_object('str',8,'dex',10,'con',10,'int',8,'wis',8,'cha',8),
    '[]'::jsonb,1,1,jsonb_build_object('actorId',v_goblin,'size','Medium'),'{}'::jsonb
  );
  INSERT INTO gm_scene.room_scenes(room_id,revision,scene_json,scene_digest,updated_by)
  VALUES (
    v_room,1,
    jsonb_build_object(
      'schemaVersion','1','generatorVersion','1.0.0','type','zindan',
      'seed','barbarian-rage-attack-acceptance','width',20,'height',20,
      'settings',jsonb_build_object('grid',true),
      'meta',jsonb_build_object('combatEncounterId',v_encounter::text),
      'geometry',jsonb_build_object('grid','[]'::jsonb),
      'entities',jsonb_build_array(
        jsonb_build_object('id','barbarian-token','kind','pc','x',0,'y',0,'actorId',v_player_two::text),
        jsonb_build_object('id','goblin-token','kind','enemy','x',1,'y',0,'actorId',v_goblin)
      )
    ),
    repeat('f',64),v_gm
  )
  ON CONFLICT(room_id) DO UPDATE
    SET revision=gm_scene.room_scenes.revision+1,scene_json=EXCLUDED.scene_json,
        scene_digest=EXCLUDED.scene_digest,updated_by=EXCLUDED.updated_by,updated_at=clock_timestamp();

  SELECT turn_no INTO v_room_turn FROM public.dnd_rooms WHERE id=v_room;
  v_marker:=format('[[SALDIRI_ISTEGI:%s:%s:%s:normal]]',
    v_player_two::text,v_goblin,'barbarian-battleaxe-001');
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_turn-1,NULL,'gm','Öfke altındaki Barbar savaş baltasıyla saldırır. '||v_marker,'party');
  FOR v_attempt IN 1..100 LOOP
    v_seed:=v_attempt;
    PERFORM setseed((v_seed::double precision-50.0)/50.0);
    v_check:=jsonb_build_object('natural',1);
    FOR v_seed_slot IN 1..64 LOOP
      v_check:=jsonb_build_object('natural',1+floor(random()*20)::integer);
      EXIT WHEN (v_check->>'natural')::integer<>1;
    END LOOP;
    EXIT WHEN (v_check->>'natural')::integer<>1;
  END LOOP;
  IF (v_check->>'natural')::integer=1 THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_ATTACK_SAFE_SEED_NOT_FOUND';
  END IF;
  PERFORM setseed((v_seed::double precision-50.0)/50.0);
  -- Drive one real weapon receipt through the outgoing Reckless advantage path
  -- only in the CORE-01A fixture where its migration is installed.
  IF to_regprocedure('public.s02_barbarian_reckless_attack_v1(text,text,uuid,bigint,bigint)') IS NOT NULL THEN
    -- Drive one real weapon receipt through the outgoing Reckless advantage path.
    UPDATE gm_combat.combatant_states
       SET resource_snapshot=jsonb_set(
         coalesce(resource_snapshot,'{}'::jsonb),
         '{barbarian_reckless_attack}',
         jsonb_build_object(
           'active',true,
           'turn_id',(SELECT turn_id::text FROM gm_combat.turn_economy
             WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text)
         ),true
       ),
       state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  
    END IF;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  v_attack:=public.s02_roll_gm_weapon_attack_v1('GME2E16','fixture-invite-16',0);
  IF v_attack->'result'->>'roll_kind'<>'weapon_attack'
     OR v_attack->'result'->>'hit'<>'true'
     OR (to_regprocedure('public.s02_barbarian_reckless_attack_v1(text,text,uuid,bigint,bigint)') IS NOT NULL
       AND v_attack->'result'->>'reckless_attack_advantage'<>'true')
     OR (to_regprocedure('public.s02_barbarian_reckless_attack_v1(text,text,uuid,bigint,bigint)') IS NOT NULL
       AND v_attack->'result'->>'mode'<>'advantage')
     OR v_attack->'result'->>'rage_applied'<>'true'
     OR (v_attack->'result'->>'rage_damage_bonus')::integer<>2
     OR (v_attack->'result'->>'damage_flat_bonus')::integer<2
     OR (v_attack->'result'->>'damage_total')::integer<>
       (v_attack->'result'->>'damage_dice_total')::integer+
       (v_attack->'result'->>'damage_flat_bonus')::integer THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_ATTACK_DAMAGE_BONUS_FAILED: %',v_attack;
  END IF;
  PERFORM set_config('request.jwt.claim.role','service_role',true);

  -- Damage resistance is part of the Combat Owner damage resolver. Temporary
  -- HP is zero in this fixture, so 8 slashing damage must remove only 4 HP.
  SELECT hit_points INTO v_hp_before FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  v_revision:=(SELECT revision FROM gm_combat.encounters WHERE encounter_id=v_encounter);
  PERFORM public.gm_v5_apply_combat_effects_v1(
    v_room,v_world,v_campaign,v_encounter,v_revision,v_gm,
    'b5000000-0000-4000-8000-000000000001',
    'b6000000-0000-4000-8000-000000000001',
    'b7000000-0000-4000-8000-000000000001',
    'barbarian-rage-resistance:'||v_receipt::text,
    'sha256:'||repeat('b',64),
    jsonb_build_array(jsonb_build_object(
      'type','damage','target_actor_id',v_player_two::text,
      'amount',8,'damage_type','slashing','magical',false
    ))
  );
  SELECT hit_points INTO v_hp_after FROM gm_combat.combatant_states
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  IF v_hp_after<>v_hp_before-4 THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_SLASHING_RESISTANCE_FAILED: before=% after=%',v_hp_before,v_hp_after;
  END IF;

  -- A new turn permits the player to end Rage as a bonus action.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       coalesce(initiative_state,'{}'::jsonb),
       '{current_actor_id}',to_jsonb(v_player_two::text),true
     ),
     revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id='b1000000-0000-4000-8000-000000000002',
         round_no=round_no+1,
         bonus_action_used=false,
         actor_id=v_player_two::text,
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  SELECT turn_id INTO v_turn_id FROM gm_combat.turn_economy
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  v_revision:=(SELECT revision FROM gm_combat.encounters WHERE encounter_id=v_encounter);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  v_roll:=public.s02_roll_gm_barbarian_rage_v1('GME2E16','fixture-invite-16','end');
  IF v_roll->>'status'<>'ready' OR v_roll->'result'->>'action'<>'end' THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_END_RECEIPT_INVALID: %',v_roll;
  END IF;
  v_end_receipt:=(v_roll->>'receipt_id')::uuid;
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_apply:=public.gm_v5_apply_s02_barbarian_rage_receipt_v1(
    v_room,v_world,v_campaign,v_encounter,v_revision,
    v_user_two,v_player_two,
    'b2000000-0000-4000-8000-000000000002',
    'b3000000-0000-4000-8000-000000000002',
    'b4000000-0000-4000-8000-000000000002',
    'barbarian-rage-end:'||v_end_receipt::text,
    'sha256:'||repeat('c',64),
    v_end_receipt
  );
  IF v_apply->>'status'<>'committed' OR v_apply->>'active'<>'false' THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_EARLY_END_FAILED: %',v_apply;
  END IF;

  -- A second turn activates Rage while wearing heavy armor. Activation still
  -- consumes a use and bonus action, but Strength advantage/damage/resistance
  -- are suppressed by the 2014 heavy-armor exception.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       coalesce(initiative_state,'{}'::jsonb),
       '{current_actor_id}',to_jsonb(v_player_two::text),true
     ),
     revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id='b1000000-0000-4000-8000-000000000003',
         round_no=round_no+1,bonus_action_used=false,actor_id=v_player_two::text,
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(
         jsonb_set(coalesce(character,'{}'::jsonb),'{armorProficiencies}',
           jsonb_build_array('light','medium'),true),
         '{classArmorProficiencies}',jsonb_build_array('light','medium'),true
       ),
       '{inventoryState}',jsonb_build_object('items',jsonb_build_array(jsonb_build_object(
         'equippedSlot','armor','snapshot',jsonb_build_object('armorType','heavy')
       ))),true
     )
   WHERE id=v_player_two AND room_id=v_room AND role='player';
  UPDATE gm_s02.bindings
     SET approved_sheet=jsonb_set(
       jsonb_set(
         jsonb_set(coalesce(approved_sheet,'{}'::jsonb),'{armorProficiencies}',
           jsonb_build_array('light','medium'),true),
         '{classArmorProficiencies}',jsonb_build_array('light','medium'),true
       ),
       '{inventoryState}',jsonb_build_object('items',jsonb_build_array(jsonb_build_object(
         'equippedSlot','armor','snapshot',jsonb_build_object('armorType','heavy')
       ))),true
     )
   WHERE room_id=v_room AND member_id=v_player_two;
  SELECT revision INTO v_sheet_revision FROM gm_s02.bindings
   WHERE room_id=v_room AND member_id=v_player_two;
  UPDATE gm_combat.combatant_states
     SET source_revision=v_sheet_revision,
         sheet_snapshot=jsonb_set(coalesce(sheet_snapshot,'{}'::jsonb),'{inventoryState}',
           jsonb_build_object('items',jsonb_build_array(jsonb_build_object(
             'equippedSlot','armor','snapshot',jsonb_build_object('armorType','heavy')
           ))),true),
         updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  UPDATE gm_s02.class_feature_resources
     SET source_revision=v_sheet_revision
   WHERE room_id=v_room AND member_id=v_player_two AND feature_key='barbarian_rage';
  v_revision:=(SELECT revision FROM gm_combat.encounters WHERE room_id=v_room AND encounter_id=v_encounter);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  v_roll:=public.s02_roll_gm_barbarian_rage_v1('GME2E16','fixture-invite-16','start');
  IF v_roll->>'status'<>'ready'
     OR v_roll->'result'->>'heavy_armor_worn'<>'true' THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_HEAVY_ARMOR_START_FAILED: %',v_roll;
  END IF;
  v_receipt:=(v_roll->>'receipt_id')::uuid;
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_revision:=(SELECT revision FROM gm_combat.encounters WHERE room_id=v_room AND encounter_id=v_encounter);
  v_apply:=public.gm_v5_apply_s02_barbarian_rage_receipt_v1(
    v_room,v_world,v_campaign,v_encounter,v_revision,
    v_user_two,v_player_two,
    'b2000000-0000-4000-8000-000000000003',
    'b3000000-0000-4000-8000-000000000003',
    'b4000000-0000-4000-8000-000000000003',
    'barbarian-rage-heavy:'||v_receipt::text,
    'sha256:'||repeat('d',64),
    v_receipt
  );
  IF v_apply->>'status'<>'committed'
     OR v_apply->>'active'<>'true'
     OR v_apply->>'benefits_active'<>'false'
     OR (v_apply->>'damage_bonus')::integer<>0
     OR (v_apply->>'uses_remaining')::integer<>0 THEN
    RAISE EXCEPTION 'V5_BARBARIAN_RAGE_HEAVY_ARMOR_BENEFITS_NOT_SUPPRESSED: %',v_apply;
  END IF;
  SELECT turn_no INTO v_room_turn FROM public.dnd_rooms WHERE id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room,v_room_turn-1,NULL,'gm',
    '[[ZAR_ISTEGI:'||v_player_two::text||':str:15:kurtarma]]','party');
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  v_check:=public.s02_roll_gm_request('GME2E16','fixture-invite-16','str','check',0);
  IF v_check->'result'->>'mode'<>'disadvantage'
     OR v_check->'result'->>'armor_rule_disadvantage'<>'true'
     OR v_check->'result'->>'rage_strength_advantage'<>'false'
     OR jsonb_array_length(v_check->'result'->'dice')<>2 THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_HEAVY_ARMOR_STRENGTH_ADVANTAGE_NOT_SUPPRESSED: %',v_check;
  END IF;
  PERFORM set_config('request.jwt.claim.role','service_role',true);

  -- Long rest is the only reset. Re-activate the player only to complete
  -- the signed campaign rest request after this synthetic combat test.
  UPDATE gm_combat.encounters SET status='ended',updated_at=clock_timestamp()
   WHERE room_id=v_room AND encounter_id=v_encounter;
  UPDATE gm_s02.class_feature_resources SET uses_remaining=0
   WHERE room_id=v_room AND member_id=v_player_two AND feature_key='barbarian_rage';

  -- The preceding shared-room Hit Die test used this same player and wrote a
  -- fresh long-rest clock. Isolate the Rage reset test by advancing only its
  -- synthetic fixture clock; production still enforces the real 24-hour gate.
  PERFORM set_config('gm_s02.rest_log_authorized','on',true);
  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),
       '{restLog}',
       coalesce(character->'restLog','{}'::jsonb) ||
         jsonb_build_object(
           'lastLongRestAt',(clock_timestamp()-interval '25 hours')::text,
           'lastRestAt',(clock_timestamp()-interval '25 hours')::text
         ),
       true
     )
   WHERE id=v_player_two AND room_id=v_room;
  PERFORM set_config('gm_s02.rest_log_authorized','off',true);

  SELECT turn_no INTO v_room_turn FROM public.dnd_rooms WHERE id=v_room;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','request','id',v_long_rest_id,'kind','long',
      'requesterId',v_player_two::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_one,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','approve','requestId',v_long_rest_id,
      'playerId',v_player_one::text
    )::text||']]','party'),
  (v_room,v_room_turn,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','applied','requestId',v_long_rest_id,
      'playerId',v_player_two::text
    )::text||']]','party');
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  v_roll:=public.s02_apply_class_feature_rest_v1('GME2E16','fixture-invite-16',v_long_rest_id);
  IF v_roll->>'status'<>'committed'
     OR v_roll->>'feature_key'<>'barbarian_rage'
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room AND member_id=v_player_two AND feature_key='barbarian_rage')<>2 THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_LONG_REST_RESET_FAILED: %',v_roll;
  END IF;
END;
$barbarian_rage$;
