-- D&D 5e 2014 Bardic Inspiration: grant range/resource/action and
-- one-time post-roll application to pending ability checks, saving throws and attacks.
-- Run after npc-roster.sql, npc-initiative-receipts.sql and the Bard migration.
DO $bardic_inspiration$
DECLARE
  v_room_id uuid := '16000000-0000-4000-8000-000000000001';
  v_player_one uuid := '16400000-0000-4000-8000-000000000001';
  v_player_two uuid := '16400000-0000-4000-8000-000000000002';
  v_user_one uuid := '71000000-0000-4000-8000-000000000001';
  v_user_two uuid := '71000000-0000-4000-8000-000000000002';
  v_room_code text;
  v_invite_key text;
  v_gm_key text;
  v_turn_no integer;
  v_encounter uuid;
  v_turn_id uuid;
  v_binding_revision bigint;
  v_sheet jsonb;
  v_scene jsonb;
  v_grant jsonb;
  v_grant_duplicate jsonb;
  v_bardic_read jsonb;
  v_roll jsonb;
  v_spend jsonb;
  v_spend_duplicate jsonb;
  v_pending jsonb;
  v_receipt_id uuid;
  v_roll_receipt_id uuid;
  v_total_before integer;
  v_total_after integer;
  v_bonus integer;
  v_uses integer;
  v_maximum integer;
  v_caught boolean;
  v_rest jsonb;
  v_song jsonb;
  v_song_duplicate jsonb;
  v_rest_target jsonb;
  v_rest_bard jsonb;
  v_target_sheet jsonb;
  v_bard_sheet jsonb;
  v_attack_sheet jsonb;
  v_attack_grant jsonb;
  v_active_inspiration jsonb;
  v_incoming_attacks jsonb;
  v_attack jsonb;
  v_attack_spend jsonb;
  v_attack_spend_duplicate jsonb;
  v_attack_apply jsonb;
  v_attack_receipt_id uuid;
  v_attack_natural integer;
  v_attack_modifier integer;
  v_attack_seed double precision;
  v_attack_target_ac integer;
  v_attack_damage integer;
  v_attack_hp_before integer;
  v_attack_hp_after integer;
  v_attack_attempt integer;
  v_countercharm jsonb;
  v_countercharm_duplicate jsonb;
  v_countercharm_roll jsonb;
  v_countercharm_round_no integer;
  v_countercharm_turn_index integer;
  v_cutting_words jsonb;
  v_pending_words jsonb;
  v_cutting_words_duplicate jsonb;
  v_cutting_roll jsonb;
  v_cutting_roll_receipt_id uuid;
  v_cutting_old_total integer;
  v_cutting_reduction integer;
  v_cutting_uses_before integer;
  v_lore_bonus jsonb;
  v_peerless jsonb;
  v_peerless_duplicate jsonb;
  v_peerless_roll jsonb;
  v_peerless_receipt_id uuid;
  v_peerless_before integer;
  v_peerless_bonus integer;
  v_peerless_after integer;
  v_superior jsonb;
  v_superior_duplicate jsonb;
  v_superior_permit uuid;
  v_encounter_row gm_combat.encounters%ROWTYPE;
  v_valor_sheet jsonb;
  v_non_valor_sheet jsonb;
  v_armor_state jsonb;
  v_weapon_definition text;
  v_valor_attack_count_before integer;
  v_battle_magic_receipt_count_before integer;
  v_attack_action_total integer;
  v_attack_action_remaining integer;
  v_song_rest_id text := 'bard-song-of-rest-short-002';
  v_song_request_id uuid := 'b3000000-0000-4000-8000-000000000001';
  v_rest_id text := 'bard-inspiration-short-rest-001';
BEGIN
  IF to_regprocedure('public.s02_bardic_inspiration_grant_v1(text,text,uuid,uuid)') IS NULL
     OR to_regprocedure('public.s02_bardic_inspiration_spend_v1(text,text,uuid,uuid)') IS NULL
     OR to_regclass('gm_s02.bardic_inspiration_effects_2014') IS NULL
     OR to_regclass('gm_s02.bardic_inspiration_grant_receipts_2014') IS NULL
     OR to_regclass('gm_s02.bardic_inspiration_spend_receipts_2014') IS NULL
     OR to_regprocedure('gm_s02.bard_is_college_of_valor_2014(jsonb)') IS NULL THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_RPC_SURFACE_MISSING';
  END IF;

  IF gm_s02.bardic_inspiration_uses_2014(8)<>1
     OR gm_s02.bardic_inspiration_uses_2014(14)<>2
     OR gm_s02.bardic_inspiration_uses_2014(16)<>3
     OR gm_s02.bardic_inspiration_die_faces_2014(1)<>6
     OR gm_s02.bardic_inspiration_die_faces_2014(5)<>8
     OR gm_s02.bardic_inspiration_die_faces_2014(10)<>10
     OR gm_s02.bardic_inspiration_die_faces_2014(15)<>12 THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_2014_SCALING_INVALID';
  END IF;

  -- College of Valor (PHB 2014) grants medium armor, shields and martial
  -- weapons from level 3. The same equipment must remain non-proficient for
  -- a Bard of another college, and level 2 must not qualify.
  v_valor_sheet:=jsonb_build_object(
    'class','Bard','level','3','subclass','valor',
    'abilityScores',jsonb_build_object('str',10,'dex',14,'con',12,'int',10,'wis',10,'cha',16),
    'inventoryState',jsonb_build_object('items',jsonb_build_array(
      jsonb_build_object('equippedSlot','armor','snapshot',jsonb_build_object(
        'armorType','medium','name','Scale Mail','stealthDisadvantage',false
      )),
      jsonb_build_object('equippedSlot','shield','snapshot',jsonb_build_object(
        'category','armor','name','Shield'
      ))
    ))
  );
  IF NOT gm_s02.bard_is_college_of_valor_2014(v_valor_sheet) THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_SUBCLASS_NOT_RECOGNIZED';
  END IF;
  v_armor_state:=gm_s02.character_armor_rule_state(v_valor_sheet);
  IF coalesce((v_armor_state->>'untrained_armor')::boolean,true)
     OR coalesce((v_armor_state->>'untrained_shield')::boolean,true)
     OR coalesce((v_armor_state->>'spellcasting_blocked')::boolean,true)
     OR gm_s02.character_armor_roll_disadvantage(v_valor_sheet,'dex','acrobatics') THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_ARMOR_OR_SHIELD_PROFICIENCY_NOT_APPLIED: %',v_armor_state;
  END IF;

  v_non_valor_sheet:=jsonb_set(v_valor_sheet,'{subclass}','"lore"'::jsonb,true);
  IF gm_s02.bard_is_college_of_valor_2014(v_non_valor_sheet) THEN
    RAISE EXCEPTION 'S02_BARD_LORE_MISIDENTIFIED_AS_VALOR';
  END IF;
  v_armor_state:=gm_s02.character_armor_rule_state(v_non_valor_sheet);
  IF NOT coalesce((v_armor_state->>'untrained_armor')::boolean,false)
     OR NOT coalesce((v_armor_state->>'untrained_shield')::boolean,false)
     OR NOT coalesce((v_armor_state->>'spellcasting_blocked')::boolean,false)
     OR NOT gm_s02.character_armor_roll_disadvantage(v_non_valor_sheet,'dex','acrobatics') THEN
    RAISE EXCEPTION 'S02_BARD_NON_VALOR_ARMOR_PENALTIES_WERE_REMOVED: %',v_armor_state;
  END IF;

  IF gm_s02.bard_is_college_of_valor_2014(
       jsonb_set(v_valor_sheet,'{level}','2'::jsonb,true)
     ) THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_PROFICIENCIES_UNLOCKED_BEFORE_LEVEL_THREE';
  END IF;
  IF gm_s02.attack_action_attack_count_2014(
       jsonb_build_object('class','Ozan','level','6','subclass','Cesaret Koleji')
     )<>2
     OR gm_s02.attack_action_attack_count_2014(
       jsonb_build_object('class','Bard','level','6','subclass','lore')
     )<>1
     OR gm_s02.attack_action_attack_count_2014(
       jsonb_build_object('class','Ozan','level','5','subclass','Cesaret Koleji')
     )<>1 THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_EXTRA_ATTACK_2014_SUBCLASS_OR_LEVEL_INVALID';
  END IF;

  -- Ensure the real S-02 weapon attack resolver uses the same approved
  -- subclass gate for martial weapon proficiency, not a UI-only label.
  v_weapon_definition:=pg_get_functiondef(
    'public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure
  );
  IF position('gm_s02.bard_is_college_of_valor_2014(v_sheet)' IN v_weapon_definition)=0
     OR position('v_weapon_category IN (''askeri'',''martial'')' IN v_weapon_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_MARTIAL_WEAPON_RESOLVER_NOT_PATCHED';
  END IF;

  SELECT room_code,invite_key,gm_key,turn_no
    INTO v_room_code,v_invite_key,v_gm_key,v_turn_no
    FROM public.dnd_rooms WHERE id=v_room_id;
  SELECT encounter_id INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room_id AND status='active'
     AND initiative_state->>'status'='active'
   LIMIT 1;
  IF v_room_code IS NULL OR v_encounter IS NULL THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_ACTIVE_FIXTURE_MISSING';
  END IF;

  -- Prepare an approved level-5 Bard with CHA 16 (3 uses, d8).
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(
         jsonb_set(
           coalesce(character,'{}'::jsonb),
           '{class}','"Bard"'::jsonb,true
         ),
         '{level}','5'::jsonb,true
       ),
       '{abilityScores}',
       coalesce(character->'abilityScores','{}'::jsonb)||jsonb_build_object('cha',16),
       true
     )
   WHERE id=v_player_two AND room_id=v_room_id AND role='player';
  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)
       ||jsonb_build_object('s02SkillRanks',jsonb_build_object('arcana',1,'history',1))
   WHERE id=v_player_two AND room_id=v_room_id AND role='player';
  SELECT character INTO v_sheet FROM public.dnd_players
   WHERE id=v_player_two AND room_id=v_room_id;
  UPDATE gm_s02.bindings
     SET approved_sheet=v_sheet
   WHERE room_id=v_room_id AND member_id=v_player_two;
  SELECT revision INTO v_binding_revision
    FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND approved_sheet IS NOT NULL AND approved_revision=revision;
  IF v_binding_revision IS NULL THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_BARD_APPROVAL_FIXTURE_INVALID';
  END IF;

  -- The player selects two already-proficient skills; GM approval commits both at rank 2.
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"71000000-0000-4000-8000-000000000002","is_anonymous":false}',true);
  v_lore_bonus:=public.s02_bard_expertise_set_choices_v1(
    v_room_code,v_invite_key,ARRAY['arcana','history']
  );
  IF v_lore_bonus->>'status'<>'pending_gm_approval'
     OR jsonb_array_length(v_lore_bonus->'skills')<>2
     OR v_lore_bonus->>'approval_required'<>'true' THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_PLAYER_SELECTION_INVALID: %',v_lore_bonus;
  END IF;
  v_caught:=false;
  BEGIN
    PERFORM public.s02_bard_expertise_set_choices_v1(
      v_room_code,v_invite_key,ARRAY['arcana']
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_BARD_EXPERTISE_EXACT_SKILL_COUNT_REQUIRED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_INCOMPLETE_SELECTION_NOT_REJECTED';
  END IF;
  PERFORM public.s02_approve_sheet(
    v_room_code,v_gm_key,v_player_two,
    jsonb_build_object('arcana',1,'history',1)
  );
  SELECT approved_sheet INTO v_sheet FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_two;
  IF v_sheet->'s02SkillRanks'->>'arcana'<>'2'
     OR v_sheet->'s02SkillRanks'->>'history'<>'2'
     OR v_sheet->'bardExpertiseSkillsApproved' IS DISTINCT FROM '["arcana","history"]'::jsonb THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_APPROVAL_NOT_PERSISTED: %',v_sheet;
  END IF;
  SELECT revision INTO v_binding_revision
    FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND approved_sheet IS NOT NULL AND approved_revision=revision;
  IF v_binding_revision IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_APPROVED_REVISION_NOT_CURRENT';
  END IF;
  v_pending:=public.s02_review_sheet(v_room_code,v_gm_key,v_player_two);
  IF v_pending->'approved_sheet'->'s02SkillRanks'->>'arcana'<>'2'
     OR v_pending->'approved_sheet'->'s02SkillRanks'->>'history'<>'2'
     OR v_pending->>'approved'<>'true' THEN
    RAISE EXCEPTION 'S02_BARD_GM_REVIEW_DOES_NOT_INCLUDE_APPROVED_EXPERTISE: %',v_pending;
  END IF;
  v_pending:=public.s02_snapshot(v_room_code,v_invite_key);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_pending->'players') player(value)
     WHERE player.value->>'id'=v_player_two::text
       AND player.value->'character'->'s02SkillRanks'->>'arcana'='2'
       AND player.value->'character'->'s02SkillRanks'->>'history'='2'
       AND player.value->'character'->'bardExpertiseSkillsApproved'='["arcana","history"]'::jsonb
  ) THEN
    RAISE EXCEPTION 'S02_BARD_PLAYER_SNAPSHOT_MISSING_APPROVED_SKILL_RANKS: %',v_pending;
  END IF;
  v_caught:=false;
  BEGIN
    PERFORM public.s02_approve_sheet(
      v_room_code,v_gm_key,v_player_two,
      jsonb_build_object('arcana',2,'history',2,'religion',2)
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_BARD_EXPERTISE_LIMIT_EXCEEDED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_THIRD_SKILL_NOT_REJECTED';
  END IF;

  -- Jack of All Trades: level-5 PB is +3, so an untrained ability check
  -- and initiative gain +1; a saving throw does not.
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Her İşten Anlar yetenek kontrolü.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_player_two::text||':int:12:kontrol]]','party');
  v_roll:=public.s02_roll_gm_request(v_room_code,v_invite_key,'int','check',0);
  IF (v_roll->'result'->>'jack_of_all_trades_bonus')::integer<>1
     OR (v_roll->'result'->>'proficiency_bonus')::integer<>3
     OR (v_roll->'result'->>'rank')::integer<>0
     OR (v_roll->'result'->>'modifier')::integer<>1
     OR (v_roll->'result'->>'total')::integer<>
          (v_roll->'result'->>'natural')::integer+1 THEN
    RAISE EXCEPTION 'S02_BARD_JACK_UNTRAINED_CHECK_NOT_APPLIED: %',v_roll;
  END IF;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Her İşten Anlar kurtarma dışı kontrol.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_player_two::text||':dex:12:kurtarma]]','party');
  v_roll:=public.s02_roll_gm_request(v_room_code,v_invite_key,'dex','check',0);
  IF (v_roll->'result'->>'jack_of_all_trades_bonus')::integer<>0
     OR (v_roll->'result'->>'modifier')::integer<>
          (v_roll->'result'->>'ability_modifier')::integer THEN
    RAISE EXCEPTION 'S02_BARD_JACK_WRONGLY_APPLIED_TO_SAVE: %',v_roll;
  END IF;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Uzmanlık Arcana kontrolü.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_player_two::text||':int:12:kontrol:arcana]]','party');
  v_roll:=public.s02_roll_gm_request(v_room_code,v_invite_key,'int','check',0);
  IF (v_roll->'result'->>'rank')::integer<>2
     OR (v_roll->'result'->>'proficiency_bonus')::integer<>3
     OR (v_roll->'result'->>'jack_of_all_trades_bonus')::integer<>0
     OR (v_roll->'result'->>'modifier')::integer<>
         (v_roll->'result'->>'ability_modifier')::integer+6
     OR (v_roll->'result'->>'total')::integer<>
         (v_roll->'result'->>'natural')::integer+6 THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_DOUBLE_PROFICIENCY_NOT_APPLIED: %',v_roll;
  END IF;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Her İşten Anlar inisiyatif.'||E'\n'||
    '[[INISIYATIF_ISTEGI:'||v_player_two::text||']]','party');
  v_roll:=public.s02_roll_gm_request(v_room_code,v_invite_key,'dex','initiative',0);
  IF (v_roll->'result'->>'jack_of_all_trades_bonus')::integer<>1
     OR (v_roll->'result'->>'modifier')::integer<>
          (v_roll->'result'->>'ability_modifier')::integer+1 THEN
    RAISE EXCEPTION 'S02_BARD_JACK_INITIATIVE_NOT_APPLIED: %',v_roll;
  END IF;

  -- Put the Bard on turn and ensure the target is an approved, living party member.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_player_two::text)),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_player_two::text,bonus_action_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  SELECT turn_id INTO v_turn_id
    FROM gm_combat.turn_economy
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  IF v_turn_id IS NULL THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_TURN_FIXTURE_MISSING';
  END IF;

  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_sheet||jsonb_build_object('size','Medium'),
         source_revision=v_binding_revision,
         conditions='[]'::jsonb,hit_points=greatest(hit_points,1),
         resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb)
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_two::text;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=coalesce(sheet_snapshot,'{}'::jsonb)||jsonb_build_object('size','Medium'),
         conditions='[]'::jsonb,hit_points=greatest(hit_points,1)
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_one::text;

  -- Test the rules-grid range at exactly 60 feet (12 five-foot cells).
  v_scene:=jsonb_build_object(
    'schemaVersion','1','type','orman','generatorVersion','1.0.0',
    'seed','bard-inspiration-test','width',20,'height',20,
    'settings',jsonb_build_object('grid',true),
    'meta',jsonb_build_object('combatEncounterId',v_encounter::text),
    'geometry',jsonb_build_object('walls','[]'::jsonb),
    'entities',jsonb_build_array(
      jsonb_build_object('id','bard-token','actorId',v_player_two::text,'kind','pc','x',0,'y',0),
      jsonb_build_object('id','ally-token','actorId',v_player_one::text,'kind','pc','x',12,'y',0)
    )
  );
  INSERT INTO gm_scene.room_scenes(room_id,revision,scene_json,scene_digest,updated_by)
  VALUES (
    v_room_id,1,v_scene,
    encode(sha256(convert_to(v_scene::text,'UTF8')),'hex'),
    v_player_two
  )
  ON CONFLICT(room_id) DO UPDATE
    SET revision=gm_scene.room_scenes.revision+1,
        scene_json=EXCLUDED.scene_json,
        scene_digest=EXCLUDED.scene_digest,
        updated_by=EXCLUDED.updated_by,
        updated_at=clock_timestamp();

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);

  v_grant:=public.s02_bardic_inspiration_grant_v1(
    v_room_code,v_invite_key,v_player_one,
    'b1000000-0000-4000-8000-000000000001'
  );
  IF v_grant->>'status'<>'committed'
     OR v_grant->'result'->>'die'<>'d8'
     OR (v_grant->'result'->>'uses_maximum')::integer<>3
     OR (v_grant->'result'->>'uses_remaining')::integer<>2
     OR (v_grant->'result'->>'range_feet')::integer<>60
     OR (v_grant->'result'->>'maximum_range_feet')::integer<>60 THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_GRANT_RESULT_INVALID: %',v_grant;
  END IF;
  v_receipt_id:=(v_grant->>'receipt_id')::uuid;

  SELECT maximum_uses,uses_remaining INTO v_maximum,v_uses
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND feature_key='bardic_inspiration';
  IF v_maximum<>3 OR v_uses<>2 THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_RESOURCE_NOT_SPENT_ONCE: max=% remaining=%',v_maximum,v_uses;
  END IF;
  IF (SELECT (character->'classResources'->'bard.bardic_inspiration'->>'current')::integer
        FROM public.dnd_players WHERE id=v_player_two)<>2
     OR (SELECT (character->'classResources'->'bard.bardic_inspiration'->>'max')::integer
        FROM public.dnd_players WHERE id=v_player_two)<>3 THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_CHARACTER_RESOURCE_NOT_SYNCED';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.turn_economy
     WHERE room_id=v_room_id AND encounter_id=v_encounter
       AND actor_id=v_player_two::text AND bonus_action_used
  ) THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_BONUS_ACTION_NOT_CONSUMED';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_s02.bardic_inspiration_effects_2014
     WHERE id=(v_grant->'result'->>'effect_id')::uuid
       AND room_id=v_room_id AND target_member_id=v_player_one
       AND status='active' AND die_faces=8
       AND expires_at>clock_timestamp()+interval '9 minutes'
  ) THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_TARGET_EFFECT_NOT_CREATED';
  END IF;

  -- Recipient-side status exposes only the caller's own active die and source identity.
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"71000000-0000-4000-8000-000000000001","is_anonymous":false}',true);
  v_bardic_read:=public.s02_bardic_inspiration_available_v1(v_room_code,v_invite_key);
  IF v_bardic_read->>'status'<>'active'
     OR v_bardic_read->>'available'<>'true'
     OR v_bardic_read->>'die'<>'d8'
     OR v_bardic_read->>'source_member_id'<>v_player_two::text
     OR v_bardic_read->>'target_member_id'<>v_player_one::text
     OR v_bardic_read ? 'source_sheet'
     OR v_bardic_read ? 'source_resources' THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_RECIPIENT_READ_INVALID: %',v_bardic_read;
  END IF;

  -- Retry must be authenticated as the original source Bard, not the recipient.
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"71000000-0000-4000-8000-000000000002","is_anonymous":false}',true);
  -- A same-turn retry returns the original grant and never spends twice.
  v_grant_duplicate:=public.s02_bardic_inspiration_grant_v1(
    v_room_code,v_invite_key,v_player_one,
    'b1000000-0000-4000-8000-000000000001'
  );
  IF v_grant_duplicate->>'status'<>'duplicate'
     OR v_grant_duplicate->>'receipt_id'<>v_receipt_id::text
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room_id AND member_id=v_player_two
            AND feature_key='bardic_inspiration')<>2 THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_GRANT_REPLAY_SPENT_TWICE: %',v_grant_duplicate;
  END IF;

  -- The recipient performs a GM-requested saving throw, then adds the die
  -- before the GM has acknowledged the outcome.
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (
    v_room_id,v_turn_no-1,NULL,'gm',
    'Ozan Esini kabul testi.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_player_one::text||':wis:14:kurtarma]]',
    'party'
  );
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  v_roll:=public.s02_roll_gm_request(
    v_room_code,v_invite_key,'wis','check',0
  );
  v_roll_receipt_id:=(v_roll->>'receipt_id')::uuid;
  v_total_before:=(v_roll->'result'->>'total')::integer;
  IF v_roll_receipt_id IS NULL OR v_roll->'result'->>'request_kind'<>'check' THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_PENDING_SAVING_THROW_MISSING: %',v_roll;
  END IF;

  v_spend:=public.s02_bardic_inspiration_spend_v1(
    v_room_code,v_invite_key,v_roll_receipt_id,
    'b2000000-0000-4000-8000-000000000001'
  );
  v_bonus:=(v_spend->'result'->>'bonus')::integer;
  v_total_after:=(v_spend->'result'->>'total')::integer;
  IF v_spend->>'status'<>'committed'
     OR v_bonus NOT BETWEEN 1 AND 8
     OR v_total_after<>v_total_before+v_bonus
     OR v_spend->'result'->>'success' IS NULL THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_SPEND_RESULT_INVALID: %',v_spend;
  END IF;

  IF (SELECT status FROM gm_s02.bardic_inspiration_effects_2014
       WHERE id=(v_grant->'result'->>'effect_id')::uuid)<>'consumed' THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_DIE_NOT_CONSUMED';
  END IF;
  IF (SELECT (rpc_result->'result'->>'total')::integer
        FROM gm_s02.roll_requests
       WHERE room_id=v_room_id AND member_id=v_player_one
         AND rpc_result->>'receipt_id'=v_roll_receipt_id::text)<>v_total_after THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_TOTAL_NOT_WRITTEN_TO_PENDING_ROLL';
  END IF;
  IF (SELECT (result->>'total')::integer
        FROM gm_s02.receipts WHERE id=v_roll_receipt_id)<>v_total_after THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_TOTAL_NOT_WRITTEN_TO_SOURCE_RECEIPT';
  END IF;

  -- A retry with the same request id returns the same bonus, without rolling again.
  v_spend_duplicate:=public.s02_bardic_inspiration_spend_v1(
    v_room_code,v_invite_key,v_roll_receipt_id,
    'b2000000-0000-4000-8000-000000000001'
  );
  IF v_spend_duplicate->>'status'<>'duplicate'
     OR v_spend_duplicate->'result'->>'bonus'<>v_spend->'result'->>'bonus'
     OR v_spend_duplicate->'result'->>'total'<>v_spend->'result'->>'total' THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_SPEND_REPLAY_CHANGED_ROLL: %',v_spend_duplicate;
  END IF;

  v_caught:=false;
  BEGIN
    PERFORM public.s02_bardic_inspiration_spend_v1(
      v_room_code,v_invite_key,v_roll_receipt_id,
      'b2000000-0000-4000-8000-000000000002'
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_BARDIC_INSPIRATION_NO_ACTIVE_DIE';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_DIE_USED_MORE_THAN_ONCE';
  END IF;

  -- The GM's pending-outcome projection must see the amended total.
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  v_pending:=public.dnd_get_gm_pending_roll_outcomes_v1(v_room_code,v_gm_key,8);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_pending->'outcomes','[]'::jsonb)) item(value)
     WHERE item.value->>'receipt_id'=v_roll_receipt_id::text
       AND (item.value->'result'->>'total')::integer=v_total_after
       AND (item.value->'result'->>'success') IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_GM_PENDING_OUTCOME_NOT_UPDATED: %',v_pending;
  END IF;

  -- Bardic Inspiration also applies to a pending weapon attack. Force a
  -- non-natural-1/non-natural-20 miss by setting target AC one above its
  -- initial total, then verify the added d8 creates damage for Combat Owner.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_player_two::text)),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),actor_id=v_player_two::text,
         action_used=false,bonus_action_used=false,reaction_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  v_attack_grant:=public.s02_bardic_inspiration_grant_v1(
    v_room_code,v_invite_key,v_player_one,
    'b1000000-0000-4000-8000-000000000002'
  );
  IF v_attack_grant->>'status'<>'committed'
     OR v_attack_grant->'result'->>'die'<>'d8' THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_ATTACK_GRANT_FAILED: %',v_attack_grant;
  END IF;

  -- Give the level-1 Wizard a canonical attack-ready sheet with proficiency
  -- in the equipped Greatsword and Medium size (no Heavy-weapon penalty).
  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)||jsonb_build_object(
       'size','Medium',
       'armorProficiencies',jsonb_build_array('light'),
       'classArmorProficiencies',jsonb_build_array('light')
     )
   WHERE id=v_player_one AND room_id=v_room_id AND role='player';
  SELECT character INTO v_attack_sheet FROM public.dnd_players
   WHERE id=v_player_one AND room_id=v_room_id;
  UPDATE gm_s02.bindings
     SET approved_sheet=v_attack_sheet
   WHERE room_id=v_room_id AND member_id=v_player_one;
  SELECT revision INTO v_binding_revision
    FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_one
     AND approved_sheet IS NOT NULL AND approved_revision=revision;
  IF v_binding_revision IS NULL THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_ATTACKER_APPROVAL_INVALID';
  END IF;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_attack_sheet||jsonb_build_object('size','Medium'),
         source_revision=v_binding_revision,
         conditions='[]'::jsonb,hit_points=greatest(hit_points,1),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_one::text;
  -- Test-fixture seeding of an encounter participant is privileged, just
  -- like the fixture seed step; gameplay HP writes remain Combat Owner-only.
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  -- Keep the target's public sheet and V5 combat HP projection aligned;
  -- Combat Owner may mirror the committed damage back to the player sheet.
  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)||jsonb_build_object('hp',100,'maxHp',100)
   WHERE id=v_player_two AND room_id=v_room_id AND role='player';
  SELECT character INTO v_bard_sheet FROM public.dnd_players
   WHERE id=v_player_two AND room_id=v_room_id;
  UPDATE gm_s02.bindings SET approved_sheet=v_bard_sheet
   WHERE room_id=v_room_id AND member_id=v_player_two;
  SELECT revision INTO v_binding_revision FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND approved_sheet IS NOT NULL AND approved_revision=revision;
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_bard_sheet||jsonb_build_object('size','Medium'),
         source_revision=v_binding_revision,
         armor_class=40,hit_points=100,maximum_hit_points=100,
         conditions='[]'::jsonb,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_two::text;

  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_player_one::text)),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),actor_id=v_player_one::text,
         action_used=false,bonus_action_used=false,reaction_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;

  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);

  -- Search actual RPC trials for a deterministic d20 in [2,19]. Each trial
  -- rolls back its temporary GM message and receipt; the chosen seed is reused.
  v_attack_natural:=0;
  FOR v_attack_attempt IN 1..400 LOOP
    v_attack_seed:=-0.99+((v_attack_attempt-1)*0.0049);
    BEGIN
      PERFORM setseed(v_attack_seed);
      INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
      VALUES(v_room_id,v_turn_no-1,NULL,'gm',
        'Ozan Esini saldırı testi.'||E'\n'||
        '[[SALDIRI_ISTEGI:'||v_player_one::text||':'||v_player_two::text||
        ':weapon-greatsword-001:normal]]','party');
      v_attack:=public.s02_roll_gm_weapon_attack_v1(v_room_code,v_invite_key,0);
      v_attack_natural:=(v_attack->'result'->>'natural')::integer;
      v_attack_modifier:=(v_attack->'result'->>'modifier')::integer;
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='rollback Bard attack seed trial';
    EXCEPTION WHEN SQLSTATE 'PZ001' THEN
      NULL;
    END;
    EXIT WHEN v_attack_natural BETWEEN 2 AND 19;
  END LOOP;
  IF v_attack_natural NOT BETWEEN 2 AND 19 THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_ATTACK_NATURAL_SEED_NOT_FOUND';
  END IF;

  IF v_attack_modifier IS NULL OR v_attack->'result'->>'mode'<>'normal' THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_ATTACK_TEST_ROLL_MODE_INVALID';
  END IF;
  v_attack_target_ac:=v_attack_natural+v_attack_modifier+1;
  UPDATE gm_combat.combatant_states
     SET armor_class=v_attack_target_ac,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_two::text;
  PERFORM setseed(v_attack_seed);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Ozan Esini saldırı testi.'||E'\n'||
    '[[SALDIRI_ISTEGI:'||v_player_one::text||':'||v_player_two::text||
    ':weapon-greatsword-001:normal]]','party');
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  v_attack:=public.s02_roll_gm_weapon_attack_v1(v_room_code,v_invite_key,0);
  v_attack_receipt_id:=(v_attack->>'receipt_id')::uuid;
  IF v_attack_receipt_id IS NULL
     OR v_attack->>'request_kind'<>'attack'
     OR (v_attack->'result'->>'natural')::integer<>v_attack_natural
     OR v_attack->'result'->>'hit'<>'false'
     OR (v_attack->'result'->>'total')::integer>=v_attack_target_ac
     OR v_attack->'result'->>'damage_total'<>'0'
     OR jsonb_array_length(v_attack->'result'->'damage_dice')<>0 THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_BASE_ATTACK_NOT_A_MISS: %',v_attack;
  END IF;

  v_attack_spend:=public.s02_bardic_inspiration_spend_v1(
    v_room_code,v_invite_key,v_attack_receipt_id,
    'b2000000-0000-4000-8000-000000000003'
  );
  v_bonus:=(v_attack_spend->'result'->>'bonus')::integer;
  IF v_attack_spend->>'status'<>'committed'
     OR v_bonus NOT BETWEEN 1 AND 8
     OR v_attack_spend->'result'->>'success'<>'true' THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_ATTACK_SPEND_FAILED: %',v_attack_spend;
  END IF;
  v_attack_spend_duplicate:=public.s02_bardic_inspiration_spend_v1(
    v_room_code,v_invite_key,v_attack_receipt_id,
    'b2000000-0000-4000-8000-000000000003'
  );
  IF v_attack_spend_duplicate->>'status'<>'duplicate'
     OR v_attack_spend_duplicate->'result'->>'bonus'<>v_attack_spend->'result'->>'bonus'
     OR v_attack_spend_duplicate->'result'->>'total'<>v_attack_spend->'result'->>'total' THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_ATTACK_REPLAY_CHANGED_RESULT: %',v_attack_spend_duplicate;
  END IF;

  SELECT * INTO v_encounter_row
    FROM gm_combat.encounters
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  IF NOT EXISTS (
    SELECT 1 FROM gm_s02.roll_requests request
      JOIN gm_s02.receipts receipt ON receipt.id=v_attack_receipt_id
     WHERE request.room_id=v_room_id AND request.member_id=v_player_one
       AND request.request_kind='attack'
       AND request.rpc_result->>'receipt_id'=v_attack_receipt_id::text
       AND request.rpc_result->'result'=receipt.result
       AND receipt.result->>'hit'='true'
       AND (receipt.result->>'total')::integer>=v_attack_target_ac
       AND (receipt.result->>'bardic_inspiration_bonus')::integer=v_bonus
       AND jsonb_array_length(receipt.result->'damage_dice')=2
       AND (receipt.result->>'damage_dice_total')::integer BETWEEN 2 AND 12
       AND (receipt.result->>'damage_total')::integer=
         greatest(0,(receipt.result->>'damage_dice_total')::integer+
           (receipt.result->>'damage_flat_bonus')::integer)
       AND receipt.result->>'damage_applied'='false'
  ) THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_ATTACK_RECEIPT_DIVERGED: %',v_attack_spend;
  END IF;
  SELECT hit_points INTO v_attack_hp_before
    FROM gm_combat.combatant_states
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_two::text;
  v_attack_damage:=(SELECT (result->>'damage_total')::integer
    FROM gm_s02.receipts WHERE id=v_attack_receipt_id);
  v_attack_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room_id,v_encounter_row.world_id,v_encounter_row.campaign_id,
    v_encounter_row.encounter_id,v_encounter_row.revision,
    v_user_one,v_player_one,
    '65000000-0000-4000-8000-000000000003',
    '66000000-0000-4000-8000-000000000003',
    '67000000-0000-4000-8000-000000000003',
    'weapon-attack:'||v_attack_receipt_id::text,
    'sha256:'||repeat('e',64),v_attack_receipt_id
  );
  IF v_attack_apply->>'status'<>'committed'
     OR v_attack_apply->>'attack_outcome'<>'hit'
     OR v_attack_apply->'combat_result'->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_ATTACK_COMBAT_OWNER_REJECTED: %',v_attack_apply;
  END IF;
  SELECT hit_points INTO v_attack_hp_after
    FROM gm_combat.combatant_states
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_two::text;
  IF v_attack_hp_after<>greatest(0,v_attack_hp_before-v_attack_damage) THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_ATTACK_DAMAGE_NOT_APPLIED: before=% damage=% after=% receipt=%',
      v_attack_hp_before,v_attack_damage,v_attack_hp_after,v_attack_apply;
  END IF;

  -- Cutting Words (College of Lore): a visible creature's pending ability
  -- check is reduced by one Bardic Inspiration die; reaction and resource are
  -- spent once, and replay does not modify the original receipt again.
  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)||jsonb_build_object(
       'class','Bard','level',3,'subclass','Bilgi Koleji',
       's02SkillRanks',jsonb_build_object('arcana',1,'history',1)
     )
   WHERE id=v_player_two AND room_id=v_room_id AND role='player';
  SELECT character INTO v_sheet FROM public.dnd_players
   WHERE id=v_player_two AND room_id=v_room_id;
  UPDATE gm_s02.bindings SET approved_sheet=v_sheet
   WHERE room_id=v_room_id AND member_id=v_player_two;
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"71000000-0000-4000-8000-000000000002","is_anonymous":false}',true);
  v_lore_bonus:=public.s02_bard_lore_set_bonus_skills_v1(
    v_room_code,v_invite_key,ARRAY['religion','performance','persuasion']
  );
  IF v_lore_bonus->>'status'<>'pending_gm_approval'
     OR jsonb_array_length(v_lore_bonus->'skills')<>3
     OR v_lore_bonus->>'approval_required'<>'true' THEN
    RAISE EXCEPTION 'S02_BARD_LORE_BONUS_SKILLS_SELECTION_INVALID: %',v_lore_bonus;
  END IF;
  v_caught:=false;
  BEGIN
    PERFORM public.s02_bard_lore_set_bonus_skills_v1(
      v_room_code,v_invite_key,ARRAY['religion','religion','stealth']
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_BARD_LORE_SKILLS_INVALID_OR_DUPLICATE';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'S02_BARD_LORE_DUPLICATE_SKILL_SELECTION_NOT_REJECTED';
  END IF;
  -- The bonus skill is not allowed to duplicate an already proficient skill.
  v_caught:=false;
  BEGIN
    PERFORM public.s02_approve_sheet(
      v_room_code,v_gm_key,v_player_two,
      jsonb_build_object('arcana',2,'history',2,'religion',1)
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_BARD_LORE_BONUS_SKILL_ALREADY_PROFICIENT';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'S02_BARD_LORE_DUPLICATE_EXISTING_PROFICIENCY_NOT_REJECTED';
  END IF;
  PERFORM public.s02_approve_sheet(
    v_room_code,v_gm_key,v_player_two,
    jsonb_build_object('arcana',1,'history',1)
  );
  SELECT approved_sheet INTO v_sheet FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_two;
  IF v_sheet->'s02SkillRanks'->>'arcana'<>'2'
     OR v_sheet->'s02SkillRanks'->>'history'<>'2'
     OR v_sheet->'s02SkillRanks'->>'religion'<>'1'
     OR v_sheet->'s02SkillRanks'->>'performance'<>'1'
     OR v_sheet->'s02SkillRanks'->>'persuasion'<>'1'
     OR v_sheet->'bardExpertiseSkillsApproved' IS DISTINCT FROM '["arcana","history"]'::jsonb
     OR v_sheet->'bardLoreBonusSkillsApproved' IS DISTINCT FROM '["religion","performance","persuasion"]'::jsonb THEN
    RAISE EXCEPTION 'S02_BARD_LORE_BONUS_SKILLS_NOT_MERGED_INTO_APPROVED_RANKS: %',v_sheet->'s02SkillRanks';
  END IF;

  -- The same GM approval function is shared with other classes; ensure
  -- non-Bard ranks remain intact after the Lore-specific merge patch.
  PERFORM public.s02_approve_sheet(
    v_room_code,v_gm_key,v_player_one,
    jsonb_build_object('stealth',1)
  );
  IF NOT EXISTS (
    SELECT 1 FROM gm_s02.bindings
     WHERE room_id=v_room_id AND member_id=v_player_one
       AND approved_sheet->'s02SkillRanks'->>'stealth'='1'
  ) THEN
    RAISE EXCEPTION 'S02_BARD_LORE_PATCH_BROKE_NON_BARD_SKILL_APPROVAL';
  END IF;

  SELECT revision INTO v_binding_revision FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND approved_sheet IS NOT NULL AND approved_revision=revision;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"71000000-0000-4000-8000-000000000002","is_anonymous":false}',true);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Ek Yeterlilikler Religion kontrolü.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_player_two::text||':int:12:kontrol:religion]]','party');
  v_roll:=public.s02_roll_gm_request(v_room_code,v_invite_key,'int','check',0);
  IF (v_roll->'result'->>'rank')::integer<>1
     OR (v_roll->'result'->>'modifier')::integer<>
        (v_roll->'result'->>'ability_modifier')::integer+
        (v_roll->'result'->>'proficiency_bonus')::integer THEN
    RAISE EXCEPTION 'S02_BARD_LORE_BONUS_SKILL_NOT_USED_IN_REAL_ROLL: %',v_roll;
  END IF;
  -- Peerless Skill: at level 14, the Lore Bard can add a d10 to
  -- their own pending ability check, but not to a saving throw.
  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)||jsonb_build_object('level','14')
   WHERE id=v_player_two AND room_id=v_room_id AND role='player';
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"71000000-0000-4000-8000-000000000002","is_anonymous":false}',true);
  v_lore_bonus:=public.s02_bard_expertise_set_choices_v1(
    v_room_code,v_invite_key,ARRAY['arcana','history','religion','performance']
  );
  IF v_lore_bonus->>'status'<>'pending_gm_approval'
     OR jsonb_array_length(v_lore_bonus->'skills')<>4 THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_LEVEL_TEN_SELECTION_INVALID: %',v_lore_bonus;
  END IF;
  v_caught:=false;
  BEGIN
    PERFORM public.s02_bard_expertise_set_choices_v1(
      v_room_code,v_invite_key,ARRAY['survival','religion','performance','persuasion']
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_BARD_EXPERTISE_PRIOR_CHOICES_MUST_BE_KEPT';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_LEVEL_TEN_REPLACED_EARLIER_CHOICES';
  END IF;
  PERFORM public.s02_approve_sheet(
    v_room_code,v_gm_key,v_player_two,
    jsonb_build_object('arcana',2,'history',2)
  );
  SELECT approved_sheet INTO v_sheet FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_two;
  IF v_sheet->'bardExpertiseSkillsApproved' IS DISTINCT FROM
       '["arcana","history","religion","performance"]'::jsonb THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_LEVEL_TEN_CHOICES_NOT_APPROVED: %',v_sheet;
  END IF;
  SELECT revision INTO v_binding_revision FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND approved_sheet IS NOT NULL AND approved_revision=revision;
  UPDATE gm_s02.class_feature_resources
     SET maximum_uses=3,uses_remaining=1,source_revision=v_binding_revision,
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND feature_key='bardic_inspiration';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_PEERLESS_RESOURCE_FIXTURE_MISSING'; END IF;
  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),
       '{classResources,bard.bardic_inspiration,current}','1'::jsonb,true
     )
   WHERE id=v_player_two AND room_id=v_room_id AND role='player';

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"71000000-0000-4000-8000-000000000002","is_anonymous":false}',true);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Emsalsiz Beceri kurtarma yasağı.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_player_two::text||':wis:12:kurtarma]]','party');
  v_peerless_roll:=public.s02_roll_gm_request(v_room_code,v_invite_key,'wis','check',0);
  v_peerless_receipt_id:=(v_peerless_roll->>'receipt_id')::uuid;
  v_caught:=false;
  BEGIN
    PERFORM public.s02_bard_peerless_skill_v1(
      v_room_code,v_invite_key,v_peerless_receipt_id,
      'c3000000-0000-4000-8000-000000000099'
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_BARD_PEERLESS_SKILL_ABILITY_CHECK_ONLY';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught OR
     (SELECT uses_remaining FROM gm_s02.class_feature_resources
       WHERE room_id=v_room_id AND member_id=v_player_two
         AND feature_key='bardic_inspiration')<>1 THEN
    RAISE EXCEPTION 'S02_BARD_PEERLESS_SKILL_WRONGLY_APPLIED_TO_SAVE';
  END IF;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Emsalsiz Beceri yetenek kontrolü.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_player_two::text||':int:12:kontrol:religion]]','party');
  v_peerless_roll:=public.s02_roll_gm_request(v_room_code,v_invite_key,'int','check',0);
  v_peerless_receipt_id:=(v_peerless_roll->>'receipt_id')::uuid;
  v_peerless_before:=(v_peerless_roll->'result'->>'total')::integer;
  v_peerless:=public.s02_bard_peerless_skill_v1(
    v_room_code,v_invite_key,v_peerless_receipt_id,
    'c3000000-0000-4000-8000-000000000001'
  );
  v_peerless_bonus:=(v_peerless->'result'->>'bonus')::integer;
  v_peerless_after:=(v_peerless->'result'->>'new_total')::integer;
  IF v_peerless->>'status'<>'committed'
     OR (v_peerless->'result'->>'die_faces')::integer<>10
     OR v_peerless_bonus NOT BETWEEN 1 AND 10
     OR v_peerless_after<>v_peerless_before+v_peerless_bonus
     OR (v_peerless->'result'->>'bard_level')::integer<>14
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room_id AND member_id=v_player_two
            AND feature_key='bardic_inspiration')<>0
     OR (SELECT character->'classResources'->'bard.bardic_inspiration'->>'current'
          FROM public.dnd_players WHERE id=v_player_two)<>'0'
     OR NOT EXISTS (
       SELECT 1 FROM gm_s02.roll_requests request
        JOIN gm_s02.receipts receipt ON receipt.id=v_peerless_receipt_id
       WHERE request.room_id=v_room_id AND request.member_id=v_player_two
         AND request.rpc_result->'result'=receipt.result
         AND receipt.result ? 'peerless_skill_bonus'
         AND (receipt.result->>'total')::integer=v_peerless_after
     ) THEN
    RAISE EXCEPTION 'S02_BARD_PEERLESS_SKILL_CHECK_NOT_APPLIED: %',v_peerless;
  END IF;
  v_peerless_duplicate:=public.s02_bard_peerless_skill_v1(
    v_room_code,v_invite_key,v_peerless_receipt_id,
    'c3000000-0000-4000-8000-000000000001'
  );
  IF v_peerless_duplicate->>'status'<>'duplicate'
     OR v_peerless_duplicate->'result'->>'bonus'<>v_peerless->'result'->>'bonus' THEN
    RAISE EXCEPTION 'S02_BARD_PEERLESS_SKILL_REPLAY_CHANGED_RESULT: %',v_peerless_duplicate;
  END IF;
  v_caught:=false;
  BEGIN
    PERFORM public.s02_bard_peerless_skill_v1(
      v_room_code,v_invite_key,v_peerless_receipt_id,
      'c3000000-0000-4000-8000-000000000002'
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_BARD_PEERLESS_SKILL_ALREADY_USED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'S02_BARD_PEERLESS_SKILL_SECOND_REQUEST_NOT_REJECTED';
  END IF;

  -- Seed one valid use for this independent subclass acceptance slice.
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=1,source_revision=v_binding_revision,
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND feature_key='bardic_inspiration';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_FIXTURE_MISSING';
  END IF;
  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),
       '{classResources,bard.bardic_inspiration,current}','1'::jsonb,true
     )
   WHERE id=v_player_two AND room_id=v_room_id AND role='player';
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_sheet||jsonb_build_object('size','Medium'),
         source_revision=v_binding_revision,state_revision=state_revision+1,
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_two::text;
  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=true
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_two::text;
  SELECT uses_remaining INTO v_cutting_uses_before
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND feature_key='bardic_inspiration';
  IF v_cutting_uses_before<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_FIXTURE_EMPTY';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Keskin Sözler yetenek kontrolü.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_player_one::text||':int:15:kontrol]]','party');
  v_roll:=public.s02_roll_gm_request(v_room_code,v_invite_key,'int','check',0);
  v_cutting_roll_receipt_id:=(v_roll->>'receipt_id')::uuid;
  IF v_cutting_roll_receipt_id IS NULL
     OR v_roll->'result'->>'roll_message' IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ABILITY_CHECK_FIXTURE_INVALID: %',v_roll;
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"71000000-0000-4000-8000-000000000002","is_anonymous":false}',true);
  v_pending_words:=public.s02_bard_pending_rolls_v1(v_room_code,v_invite_key);
  IF v_pending_words->>'status'<>'ok'
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_pending_words->'items') item(value)
        WHERE item.value->>'receipt_id'=v_cutting_roll_receipt_id::text
          AND item.value->>'roll_kind'='ability_check'
          AND item.value->>'member_id'=v_player_one::text
     ) THEN
    RAISE EXCEPTION 'S02_BARD_PENDING_CUTTING_ROLL_PICKER_MISSING_TARGET: %',v_pending_words;
  END IF;
  -- A deafened target cannot hear the Bard and is immune to Cutting Words.
  UPDATE gm_combat.combatant_states
     SET conditions=jsonb_build_array(jsonb_build_object('condition_id','deafened')),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_one::text;
  v_caught:=false;
  BEGIN
    PERFORM public.s02_bard_cutting_words_v1(
      v_room_code,v_invite_key,v_cutting_roll_receipt_id,'ability_check',
      'c2000000-0000-4000-8000-000000000099'
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DEAF_TARGET_NOT_IMMUNE';
  END IF;
  UPDATE gm_combat.combatant_states
     SET conditions='[]'::jsonb,state_revision=state_revision+1,
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_one::text;

  v_cutting_words:=public.s02_bard_cutting_words_v1(
    v_room_code,v_invite_key,v_cutting_roll_receipt_id,'ability_check',
    'c2000000-0000-4000-8000-000000000002'
  );
  IF v_cutting_words->>'status'<>'committed'
     OR (v_cutting_words->'result'->>'die_faces')::integer<>10
     OR (v_cutting_words->'result'->>'reduction')::integer NOT BETWEEN 1 AND 10
     OR (v_cutting_words->'result'->>'distance_feet')::integer>60
     OR (v_cutting_words->'result'->>'uses_remaining')::integer<>v_cutting_uses_before-1
     OR (SELECT reaction_available FROM gm_combat.combatant_reaction_states
          WHERE room_id=v_room_id AND encounter_id=v_encounter
            AND actor_id=v_player_two::text) IS DISTINCT FROM false
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room_id AND member_id=v_player_two
            AND feature_key='bardic_inspiration')<>v_cutting_uses_before-1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ABILITY_CHECK_NOT_APPLIED: result=% before=% after=% reaction=% resource=%',
      v_cutting_words,v_cutting_uses_before,
      (SELECT uses_remaining FROM gm_s02.class_feature_resources
        WHERE room_id=v_room_id AND member_id=v_player_two AND feature_key='bardic_inspiration'),
      (SELECT reaction_available FROM gm_combat.combatant_reaction_states
        WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text),
      (SELECT uses_remaining FROM gm_s02.class_feature_resources
        WHERE room_id=v_room_id AND member_id=v_player_two AND feature_key='bardic_inspiration');
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_s02.roll_requests request
      JOIN gm_s02.receipts receipt ON receipt.id=v_cutting_roll_receipt_id
     WHERE request.room_id=v_room_id AND request.member_id=v_player_one
       AND request.request_kind='check'
       AND request.rpc_result->'result'=receipt.result
       AND receipt.result ? 'cutting_words_reduction'
       AND (receipt.result->>'total')::integer=
         (receipt.result->>'natural')::integer+
         (receipt.result->>'modifier')::integer-
         (receipt.result->>'cutting_words_reduction')::integer
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ABILITY_RECEIPT_NOT_SYNCED';
  END IF;
  v_cutting_words_duplicate:=public.s02_bard_cutting_words_v1(
    v_room_code,v_invite_key,v_cutting_roll_receipt_id,'ability_check',
    'c2000000-0000-4000-8000-000000000002'
  );
  IF v_cutting_words_duplicate->>'status'<>'duplicate'
     OR v_cutting_words_duplicate->>'receipt_id'<>v_cutting_words->>'receipt_id'
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room_id AND member_id=v_player_two
            AND feature_key='bardic_inspiration')<>v_cutting_uses_before-1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REPLAY_INVALID: %',v_cutting_words_duplicate;
  END IF;

  -- Countercharm: level 6, one action, 30-foot hearing aura, and expiry
  -- after the end of the Bard's next turn.
  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)||jsonb_build_object(
       'level','6','bardExpertiseSkills',jsonb_build_array('arcana','history')
     )
   WHERE id=v_player_two AND room_id=v_room_id AND role='player';
  SELECT character INTO v_sheet FROM public.dnd_players
   WHERE id=v_player_two AND room_id=v_room_id;
  PERFORM public.s02_approve_sheet(
    v_room_code,v_gm_key,v_player_two,
    jsonb_build_object('arcana',2,'history',2,'religion',1,'performance',1,'persuasion',1)
  );
  SELECT approved_sheet INTO v_sheet FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_two;
  SELECT revision INTO v_binding_revision FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND approved_sheet IS NOT NULL AND approved_revision=revision;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_sheet||jsonb_build_object('size','Medium'),
         source_revision=v_binding_revision,state_revision=state_revision+1,
         conditions='[]'::jsonb,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_two::text;

  SELECT round_no,turn_index
    INTO v_countercharm_round_no,v_countercharm_turn_index
    FROM gm_combat.turn_economy
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       initiative_state,'{current_actor_id}',to_jsonb(v_player_two::text),true
     ),updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET actor_id=v_player_two::text,action_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;

  -- Move the ally to exactly 30 feet and refresh the authoritative scene digest.
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{entities,1,x}',to_jsonb(6),false),
         revision=revision+1,
         scene_digest=encode(sha256(convert_to(
           jsonb_set(scene_json,'{entities,1,x}',to_jsonb(6),false)::text,'UTF8'
         )),'hex'),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  v_countercharm:=public.s02_bard_countercharm_v1(
    v_room_code,v_invite_key,'c1000000-0000-4000-8000-000000000001'
  );
  IF v_countercharm->>'status'<>'committed'
     OR v_countercharm->'result'->>'feature_key'<>'bard_countercharm'
     OR (v_countercharm->'result'->>'range_feet')::integer<>30
     OR (v_countercharm->'result'->>'expires_round_no')::integer<>v_countercharm_round_no+1
     OR (v_countercharm->'result'->>'expires_turn_index')::integer<>v_countercharm_turn_index
     OR NOT EXISTS (
       SELECT 1 FROM gm_combat.turn_economy
        WHERE room_id=v_room_id AND encounter_id=v_encounter
          AND actor_id=v_player_two::text AND action_used
     ) THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_ACTIVATION_INVALID: %',v_countercharm;
  END IF;
  v_countercharm_duplicate:=public.s02_bard_countercharm_v1(
    v_room_code,v_invite_key,'c1000000-0000-4000-8000-000000000001'
  );
  IF v_countercharm_duplicate->>'status'<>'duplicate'
     OR v_countercharm_duplicate->>'receipt_id'<>v_countercharm->>'receipt_id' THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_REPLAY_INVALID: %',v_countercharm_duplicate;
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Karşıezgi korku kurtarması.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_player_one::text||':wis:15:kurtarma:frightened]]','party');
  v_countercharm_roll:=public.s02_roll_gm_request(v_room_code,v_invite_key,'wis','check',0);
  IF v_countercharm_roll->'result'->>'countercharm_applied'<>'true'
     OR v_countercharm_roll->'result'->>'countercharm_condition'<>'frightened'
     OR v_countercharm_roll->'result'->>'mode'<>'advantage'
     OR jsonb_array_length(v_countercharm_roll->'result'->'dice')<>2 THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_30FT_ADVANTAGE_MISSING: %',v_countercharm_roll;
  END IF;

  -- At 35 feet the ally no longer receives the advantage.
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{entities,1,x}',to_jsonb(7),false),
         revision=revision+1,
         scene_digest=encode(sha256(convert_to(
           jsonb_set(scene_json,'{entities,1,x}',to_jsonb(7),false)::text,'UTF8'
         )),'hex'),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Karşıezgi menzil dışı kurtarması.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_player_one::text||':wis:15:kurtarma:charmed]]','party');
  v_countercharm_roll:=public.s02_roll_gm_request(v_room_code,v_invite_key,'wis','check',0);
  IF v_countercharm_roll->'result'->>'countercharm_applied'<>'false'
     OR v_countercharm_roll->'result'->>'mode'<>'normal'
     OR jsonb_array_length(v_countercharm_roll->'result'->'dice')<>1 THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_35FT_RANGE_NOT_ENFORCED: %',v_countercharm_roll;
  END IF;

  -- Deafened allies cannot hear the performance, even while in range.
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{entities,1,x}',to_jsonb(6),false),
         revision=revision+1,
         scene_digest=encode(sha256(convert_to(
           jsonb_set(scene_json,'{entities,1,x}',to_jsonb(6),false)::text,'UTF8'
         )),'hex'),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id;
  UPDATE gm_combat.combatant_states
     SET conditions=jsonb_build_array(jsonb_build_object('condition_id','deafened')),
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_one::text;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Karşıezgi sağır müttefik kurtarması.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_player_one::text||':wis:15:kurtarma:frightened]]','party');
  v_countercharm_roll:=public.s02_roll_gm_request(v_room_code,v_invite_key,'wis','check',0);
  IF v_countercharm_roll->'result'->>'countercharm_applied'<>'false'
     OR v_countercharm_roll->'result'->>'mode'<>'normal' THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_DEAFNESS_NOT_ENFORCED: %',v_countercharm_roll;
  END IF;
  UPDATE gm_combat.combatant_states
     SET conditions='[]'::jsonb,state_revision=state_revision+1,
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_one::text;

  -- The effect persists through the next Bard turn (inclusive).
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       jsonb_set(initiative_state,'{round}',to_jsonb(v_countercharm_round_no+1),true),
       '{turn_index}',to_jsonb(v_countercharm_turn_index),true
     ),updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET round_no=v_countercharm_round_no+1,turn_index=v_countercharm_turn_index,
         actor_id=v_player_two::text,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Karşıezgi sonraki Ozan sırası.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_player_one::text||':wis:15:kurtarma:frightened]]','party');
  v_countercharm_roll:=public.s02_roll_gm_request(v_room_code,v_invite_key,'wis','check',0);
  IF v_countercharm_roll->'result'->>'countercharm_applied'<>'true'
     OR v_countercharm_roll->'result'->>'mode'<>'advantage' THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_NEXT_TURN_EXPIRY_EARLY: %',v_countercharm_roll;
  END IF;

  -- Once the Bard's next turn has ended (next turn index), the aura expires.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(
       jsonb_set(initiative_state,'{turn_index}',to_jsonb(v_countercharm_turn_index+1),true),
       '{current_actor_id}',to_jsonb(v_player_one::text),true
     ),updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_index=v_countercharm_turn_index+1,actor_id=v_player_one::text,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Karşıezgi süresi doldu.'||E'\n'||
    '[[ZAR_ISTEGI:'||v_player_one::text||':wis:15:kurtarma:frightened]]','party');
  v_countercharm_roll:=public.s02_roll_gm_request(v_room_code,v_invite_key,'wis','check',0);
  IF v_countercharm_roll->'result'->>'countercharm_applied'<>'false'
     OR v_countercharm_roll->'result'->>'mode'<>'normal' THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_NEXT_TURN_EXPIRY_NOT_ENFORCED: %',v_countercharm_roll;
  END IF;

  -- College of Valor Combat Inspiration: a recipient can add the die to a hit's
  -- damage, or spend a reaction to add it to AC against a pending incoming hit.
  -- This runs before the encounter is ended so the test uses the same real fixture.
  SELECT character INTO v_attack_sheet
    FROM public.dnd_players
   WHERE id=v_player_one AND room_id=v_room_id AND role='player';
  v_attack_sheet:=coalesce(v_attack_sheet,'{}'::jsonb)
    ||jsonb_build_object('hp',100,'maxHp',100);
  UPDATE public.dnd_players SET character=v_attack_sheet
   WHERE id=v_player_one AND room_id=v_room_id AND role='player';
  UPDATE gm_s02.bindings SET approved_sheet=v_attack_sheet
   WHERE room_id=v_room_id AND member_id=v_player_one;
  SELECT revision INTO v_binding_revision
    FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_one
     AND approved_sheet IS NOT NULL AND approved_revision=revision;
  IF v_binding_revision IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RECIPIENT_APPROVAL_INVALID';
  END IF;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_attack_sheet,source_revision=v_binding_revision,
         conditions='[]'::jsonb,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_one::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RECIPIENT_COMBATANT_MISSING'; END IF;
  IF jsonb_typeof(v_attack_sheet->'inventoryState'->'items') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_GREATSWORD_FIXTURE_MISSING';
  END IF;

  SELECT character INTO v_bard_sheet
    FROM public.dnd_players
   WHERE id=v_player_two AND room_id=v_room_id AND role='player';
  v_bard_sheet:=coalesce(v_bard_sheet,'{}'::jsonb)||jsonb_build_object(
    'class','Bard','level','6','subclass','valor','size','Medium',
    'abilityScores',coalesce(v_bard_sheet->'abilityScores','{}'::jsonb)
      ||jsonb_build_object('str',10,'dex',14,'cha',16),
    'inventoryState',v_attack_sheet->'inventoryState',
    'hp',100,'maxHp',100,
    'weaponProficiencies','[]'::jsonb,
    'classWeaponProficiencies','[]'::jsonb
  );
  UPDATE public.dnd_players
     SET character=v_bard_sheet
   WHERE id=v_player_two AND room_id=v_room_id AND role='player';
  UPDATE gm_s02.bindings
     SET approved_sheet=v_bard_sheet
   WHERE room_id=v_room_id AND member_id=v_player_two;
  SELECT revision INTO v_binding_revision
    FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND approved_sheet IS NOT NULL AND approved_revision=revision;
  IF v_binding_revision IS NULL
     OR NOT gm_s02.bard_is_college_of_valor_2014(v_bard_sheet) THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_VALOR_APPROVAL_INVALID';
  END IF;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_bard_sheet,source_revision=v_binding_revision,
         conditions='[]'::jsonb,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id=v_player_two::text AND actor_type='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_BARD_COMBATANT_MISSING'; END IF;
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE gm_combat.combatant_states
     SET hit_points=100,maximum_hit_points=100,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter
     AND actor_id IN (v_player_one::text,v_player_two::text);
  PERFORM set_config('gm_combat.hp_write_authorized','off',true);
  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)||jsonb_build_object('hp',100,'maxHp',100)
   WHERE room_id=v_room_id AND id IN (v_player_one,v_player_two) AND role='player';

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
  ) VALUES (
    v_room_id,v_player_two,'bardic_inspiration',3,3,'short_or_long_rest',v_binding_revision
  )
  ON CONFLICT (room_id,member_id,feature_key) DO UPDATE
    SET maximum_uses=3,uses_remaining=3,reset_kind='short_or_long_rest',
        source_revision=EXCLUDED.source_revision,updated_at=clock_timestamp();

  UPDATE gm_s02.bardic_inspiration_effects_2014
     SET status='expired'
   WHERE room_id=v_room_id AND target_member_id=v_player_one AND status='active';

  -- Countercharm's final fixture leaves the ally 30 feet away. Move the
  -- two melee combatants to 5 feet and refresh the authoritative scene digest.
  UPDATE gm_scene.room_scenes
     SET scene_json=jsonb_set(scene_json,'{entities,1,x}',to_jsonb(1),false),
         revision=revision+1,
         scene_digest=encode(sha256(convert_to(
           jsonb_set(scene_json,'{entities,1,x}',to_jsonb(1),false)::text,'UTF8'
         )),'hex'),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id;

  -- Grant #1 is a bonus action on the Valor Bard's turn.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_player_two::text),true),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),actor_id=v_player_two::text,
         action_used=false,bonus_action_used=false,reaction_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  v_attack_grant:=public.s02_bardic_inspiration_grant_v1(
    v_room_code,v_invite_key,v_player_one,'b4100000-0000-4000-8000-000000000001'
  );
  IF v_attack_grant->>'status'<>'committed'
     OR v_attack_grant->'result'->>'die'<>'d8' THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DAMAGE_GRANT_FAILED: %',v_attack_grant;
  END IF;

  -- The recipient can see their current Valor die without receiving the
  -- Bard's private character sheet or resource data.
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"71000000-0000-4000-8000-000000000001","is_anonymous":false}',true);
  v_active_inspiration:=public.s02_bard_combat_inspiration_available_v1(v_room_code,v_invite_key);
  IF v_active_inspiration->>'status'<>'active'
     OR v_active_inspiration->>'available'<>'true'
     OR v_active_inspiration->>'die'<>'d8'
     OR v_active_inspiration->>'source_member_id'<>v_player_two::text
     OR v_active_inspiration->>'target_member_id'<>v_player_one::text
     OR v_active_inspiration ? 'source_sheet' THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RECIPIENT_READ_INVALID: %',v_active_inspiration;
  END IF;

  -- Player one's hit: damage mode adds the die without spending a reaction.
  UPDATE gm_combat.combatant_states
     SET armor_class=1,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_player_one::text),true),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),actor_id=v_player_one::text,
         action_used=false,bonus_action_used=false,reaction_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);

  v_attack_natural:=0;
  FOR v_attack_attempt IN 1..400 LOOP
    v_attack_seed:=-0.99+((v_attack_attempt-1)*0.0049);
    BEGIN
      PERFORM setseed(v_attack_seed);
      INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
      VALUES(v_room_id,v_turn_no-1,NULL,'gm',
        'Cesaret Esini hasar testi.'||E'\n'||
        '[[SALDIRI_ISTEGI:'||v_player_one::text||':'||v_player_two::text||
        ':weapon-greatsword-001:normal]]','party');
      v_attack:=public.s02_roll_gm_weapon_attack_v1(v_room_code,v_invite_key,0);
      v_attack_natural:=(v_attack->'result'->>'natural')::integer;
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='rollback Valor damage seed trial';
    EXCEPTION WHEN SQLSTATE 'PZ001' THEN
      NULL;
    END;
    EXIT WHEN v_attack_natural BETWEEN 2 AND 19;
  END LOOP;
  IF v_attack_natural NOT BETWEEN 2 AND 19 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DAMAGE_SEED_NOT_FOUND';
  END IF;
  PERFORM setseed(v_attack_seed);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Cesaret Esini hasar testi.'||E'\n'||
    '[[SALDIRI_ISTEGI:'||v_player_one::text||':'||v_player_two::text||
    ':weapon-greatsword-001:normal]]','party');
  v_attack:=public.s02_roll_gm_weapon_attack_v1(v_room_code,v_invite_key,0);
  v_attack_receipt_id:=(v_attack->>'receipt_id')::uuid;
  IF v_attack_receipt_id IS NULL OR v_attack->'result'->>'hit'<>'true' THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DAMAGE_ATTACK_NOT_HIT: %',v_attack;
  END IF;
  v_caught:=false;
  BEGIN
    PERFORM public.s02_bard_combat_inspiration_v1(
      v_room_code,v_invite_key,v_attack_receipt_id,NULL,
      'b4200000-0000-4000-8000-000000000000'
    );
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_BARD_COMBAT_INSPIRATION_AUTH_OR_INPUT_INVALID';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_NULL_MODE_WAS_ACCEPTED';
  END IF;
  v_attack_damage:=(v_attack->'result'->>'damage_total')::integer;
  SELECT hit_points INTO v_attack_hp_before
    FROM gm_combat.combatant_states
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text;

  v_attack_spend:=public.s02_bard_combat_inspiration_v1(
    v_room_code,v_invite_key,v_attack_receipt_id,'weapon_damage',
    'b4200000-0000-4000-8000-000000000001'
  );
  v_bonus:=(v_attack_spend->>'bonus')::integer;
  IF v_attack_spend->>'status'<>'committed'
     OR v_bonus NOT BETWEEN 1 AND 8
     OR v_attack_spend->>'reaction_spent'<>'false'
     OR (v_attack_spend->'result'->>'damage_total')::integer<>v_attack_damage+v_bonus
     OR (SELECT result->>'damage_total' FROM gm_s02.receipts WHERE id=v_attack_receipt_id)
          <>(v_attack_damage+v_bonus)::text
     OR (SELECT rpc_result #>> '{result,damage_total}' FROM gm_s02.roll_requests
          WHERE room_id=v_room_id AND member_id=v_player_one
            AND rpc_result->>'receipt_id'=v_attack_receipt_id::text)<>(v_attack_damage+v_bonus)::text THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DAMAGE_BONUS_NOT_COMMITTED: %',v_attack_spend;
  END IF;
  IF coalesce((SELECT reaction_available FROM gm_combat.combatant_reaction_states
        WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_one::text),false)
       IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DAMAGE_WRONGLY_SPENT_REACTION';
  END IF;
  v_attack_spend_duplicate:=public.s02_bard_combat_inspiration_v1(
    v_room_code,v_invite_key,v_attack_receipt_id,'weapon_damage',
    'b4200000-0000-4000-8000-000000000001'
  );
  IF v_attack_spend_duplicate->>'status'<>'duplicate'
     OR v_attack_spend_duplicate->>'bonus'<>v_attack_spend->>'bonus'
     OR v_attack_spend_duplicate->'result'->>'damage_total'<>v_attack_spend->'result'->>'damage_total' THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DAMAGE_REPLAY_INVALID: %',v_attack_spend_duplicate;
  END IF;

  SELECT * INTO v_encounter_row
    FROM gm_combat.encounters WHERE room_id=v_room_id AND encounter_id=v_encounter;
  v_attack_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room_id,v_encounter_row.world_id,v_encounter_row.campaign_id,
    v_encounter_row.encounter_id,v_encounter_row.revision,
    v_user_one,v_player_one,
    '65000000-0000-4000-8000-000000000041',
    '66000000-0000-4000-8000-000000000041',
    '67000000-0000-4000-8000-000000000041',
    'valor-damage:'||v_attack_receipt_id::text,
    'sha256:'||repeat('a',64),v_attack_receipt_id
  );
  IF v_attack_apply->>'status'<>'committed'
     OR v_attack_apply->>'attack_outcome'<>'hit'
     OR v_attack_apply->'combat_result'->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DAMAGE_OWNER_REJECTED: %',v_attack_apply;
  END IF;
  SELECT hit_points INTO v_attack_hp_after
    FROM gm_combat.combatant_states
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  IF v_attack_hp_after<>greatest(0,v_attack_hp_before-v_attack_damage-v_bonus) THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_DAMAGE_NOT_APPLIED: before=% damage=% bonus=% after=%',
      v_attack_hp_before,v_attack_damage,v_bonus,v_attack_hp_after;
  END IF;

  -- Grant #2 is on a fresh Bard turn. The incoming weapon attack is a known
  -- hit on the pre-bonus AC; the defensive die must turn it into a miss.
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_player_two::text),true),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),actor_id=v_player_two::text,
         action_used=false,bonus_action_used=false,reaction_used=false,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  v_attack_grant:=public.s02_bardic_inspiration_grant_v1(
    v_room_code,v_invite_key,v_player_one,'b4100000-0000-4000-8000-000000000002'
  );
  IF v_attack_grant->>'status'<>'committed'
     OR v_attack_grant->'result'->>'die'<>'d8' THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_AC_GRANT_FAILED: %',v_attack_grant;
  END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=true,last_spent_at=NULL,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_one::text;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_player_two::text),true),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  -- Keep the Bard's grant turn_id: the action can still be used after the bonus action.
  UPDATE gm_combat.turn_economy
     SET action_used=false,bonus_action_used=true,reaction_used=false,
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  v_attack_natural:=0;
  v_attack_modifier:=0;
  v_attack_target_ac:=0;
  FOR v_attack_attempt IN 1..400 LOOP
    v_attack_seed:=-0.99+((v_attack_attempt-1)*0.0049);
    BEGIN
      PERFORM setseed(v_attack_seed);
      INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
      VALUES(v_room_id,v_turn_no-1,NULL,'gm',
        'Cesaret Esini savunma testi.'||E'\n'||
        '[[SALDIRI_ISTEGI:'||v_player_two::text||':'||v_player_one::text||
        ':weapon-greatsword-001:normal]]','party');
      v_attack:=public.s02_roll_gm_weapon_attack_v1(v_room_code,v_invite_key,0);
      v_attack_natural:=(v_attack->'result'->>'natural')::integer;
      v_attack_modifier:=(v_attack->'result'->>'modifier')::integer;
      v_attack_target_ac:=(v_attack->'result'->>'total')::integer;
      RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='rollback Valor AC seed trial';
    EXCEPTION WHEN SQLSTATE 'PZ001' THEN
      NULL;
    END;
    EXIT WHEN v_attack_natural BETWEEN 2 AND 19 AND v_attack_modifier=3;
  END LOOP;
  IF v_attack_natural NOT BETWEEN 2 AND 19 OR v_attack_modifier<>3
     OR v_attack_target_ac<>v_attack_natural+3 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_VALOR_MARTIAL_PROFICIENCY_INVALID: natural=% modifier=% total=%',
      v_attack_natural,v_attack_modifier,v_attack_target_ac;
  END IF;
  UPDATE gm_combat.combatant_states
     SET armor_class=v_attack_target_ac,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_one::text;
  PERFORM setseed(v_attack_seed);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Cesaret Esini savunma testi.'||E'\n'||
    '[[SALDIRI_ISTEGI:'||v_player_two::text||':'||v_player_one::text||
    ':weapon-greatsword-001:normal]]','party');
  v_attack:=public.s02_roll_gm_weapon_attack_v1(v_room_code,v_invite_key,0);
  v_attack_receipt_id:=(v_attack->>'receipt_id')::uuid;
  IF v_attack_receipt_id IS NULL
     OR v_attack->'result'->>'hit'<>'true'
     OR (v_attack->'result'->>'total')::integer<>(v_attack->'result'->>'target_ac')::integer
     OR v_attack->'result'->>'proficient'<>'true'
     OR (v_attack->'result'->>'proficiency_bonus')::integer<>3 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_VALOR_ATTACK_INVALID: %',v_attack;
  END IF;
  v_attack_target_ac:=(v_attack->'result'->>'target_ac')::integer;
  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"71000000-0000-4000-8000-000000000001","is_anonymous":false}',true);
  v_incoming_attacks:=public.s02_bard_valor_incoming_attacks_v1(v_room_code,v_invite_key);
  IF v_incoming_attacks->>'status'<>'ok'
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_incoming_attacks->'items') item(value)
        WHERE item.value->>'receipt_id'=v_attack_receipt_id::text
          AND item.value->>'attacker_member_id'=v_player_two::text
          AND item.value->>'die'='d8'
     ) THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_INCOMING_ATTACK_PICKER_MISSING_TARGET: %',v_incoming_attacks;
  END IF;
  SELECT hit_points INTO v_attack_hp_before
    FROM gm_combat.combatant_states
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_one::text;

  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  v_attack_spend:=public.s02_bard_combat_inspiration_v1(
    v_room_code,v_invite_key,v_attack_receipt_id,'armor_class',
    'b4200000-0000-4000-8000-000000000002'
  );
  v_bonus:=(v_attack_spend->>'bonus')::integer;
  IF v_attack_spend->>'status'<>'committed'
     OR v_bonus NOT BETWEEN 1 AND 8
     OR v_attack_spend->>'reaction_spent'<>'true'
     OR (v_attack_spend->'result'->>'target_ac')::integer<>v_attack_target_ac+v_bonus
     OR v_attack_spend->'result'->>'hit'<>'false'
     OR v_attack_spend->'result'->>'damage_total'<>'0'
     OR jsonb_array_length(v_attack_spend->'result'->'damage_dice')<>0 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_AC_REDUCTION_NOT_COMMITTED: %',v_attack_spend;
  END IF;
  IF coalesce((SELECT reaction_available FROM gm_combat.combatant_reaction_states
        WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_one::text),true)
       IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_REACTION_NOT_SPENT';
  END IF;
  v_attack_spend_duplicate:=public.s02_bard_combat_inspiration_v1(
    v_room_code,v_invite_key,v_attack_receipt_id,'armor_class',
    'b4200000-0000-4000-8000-000000000002'
  );
  IF v_attack_spend_duplicate->>'status'<>'duplicate'
     OR v_attack_spend_duplicate->>'bonus'<>v_attack_spend->>'bonus'
     OR v_attack_spend_duplicate->'result'->>'target_ac'<>v_attack_spend->'result'->>'target_ac' THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_AC_REPLAY_INVALID: %',v_attack_spend_duplicate;
  END IF;

  SELECT * INTO v_encounter_row
    FROM gm_combat.encounters WHERE room_id=v_room_id AND encounter_id=v_encounter;
  v_attack_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room_id,v_encounter_row.world_id,v_encounter_row.campaign_id,
    v_encounter_row.encounter_id,v_encounter_row.revision,
    v_user_two,v_player_two,
    '65000000-0000-4000-8000-000000000042',
    '66000000-0000-4000-8000-000000000042',
    '67000000-0000-4000-8000-000000000042',
    'valor-ac:'||v_attack_receipt_id::text,
    'sha256:'||repeat('b',64),v_attack_receipt_id
  );
  IF v_attack_apply->>'status'<>'committed'
     OR v_attack_apply->>'attack_outcome'<>'miss'
     OR v_attack_apply->'combat_result'->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_AC_OWNER_REJECTED: %',v_attack_apply;
  END IF;
  SELECT hit_points INTO v_attack_hp_after
    FROM gm_combat.combatant_states
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_one::text;
  IF v_attack_hp_after<>v_attack_hp_before THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_AC_DID_NOT_PREVENT_DAMAGE: before=% after=%',
      v_attack_hp_before,v_attack_hp_after;
  END IF;
  -- Real 2014 Valor Extra Attack: two separate attack receipts are allowed
  -- for the same non-Loading weapon, but no third attack may be rolled.
  v_bard_sheet:=jsonb_set(v_bard_sheet,'{subclass}',to_jsonb('Cesaret Koleji'::text),true);
  v_bard_sheet:=jsonb_set(v_bard_sheet,'{subclassName}',to_jsonb('Cesaret Koleji'::text),true);
  UPDATE public.dnd_players SET character=v_bard_sheet
   WHERE id=v_player_two AND room_id=v_room_id AND role='player';
  UPDATE gm_s02.bindings SET approved_sheet=v_bard_sheet
   WHERE room_id=v_room_id AND member_id=v_player_two;
  SELECT revision INTO v_binding_revision
    FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND approved_sheet IS NOT NULL AND approved_revision=revision;
  IF v_binding_revision IS NULL
     OR gm_s02.attack_action_attack_count_2014(v_bard_sheet)<>2 THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_EXTRA_ATTACK_TURKISH_SUBCLASS_NOT_APPROVED';
  END IF;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_bard_sheet,source_revision=v_binding_revision,
         conditions='[]'::jsonb,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_VALOR_EXTRA_ATTACK_COMBATANT_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET armor_class=1,conditions='[]'::jsonb,
         state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_one::text;
  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_player_two::text),true),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  UPDATE gm_combat.turn_economy
     SET turn_id=gen_random_uuid(),actor_id=v_player_two::text,
         action_used=false,bonus_action_used=false,reaction_used=false,
         two_weapon_attack_eligible=false,attack_action_weapon_instance_id=NULL,
         attack_action_attacks_total=1,attack_action_attacks_remaining=0,
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_VALOR_EXTRA_ATTACK_TURN_FIXTURE_MISSING'; END IF;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  SELECT count(*) INTO v_valor_attack_count_before
    FROM gm_s02.receipts
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND result->>'encounter_id'=v_encounter::text
     AND result->>'weapon_instance_id'='weapon-greatsword-001'
     AND result->>'roll_kind'='weapon_attack';

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Cesaret Koleji ilk Ek Saldırı.'||E'\n'||
    '[[SALDIRI_ISTEGI:'||v_player_two::text||':'||v_player_one::text||
    ':weapon-greatsword-001:normal]]','party');
  v_attack:=public.s02_roll_gm_weapon_attack_v1(v_room_code,v_invite_key,0);
  v_attack_receipt_id:=(v_attack->>'receipt_id')::uuid;
  IF v_attack_receipt_id IS NULL
     OR v_attack->'result'->>'attack_action_attacks_total'<>'2'
     OR v_attack->'result'->>'proficient'<>'true'
     OR (v_attack->'result'->>'proficiency_bonus')::integer<>3 THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_EXTRA_ATTACK_FIRST_RECEIPT_INVALID: %',v_attack;
  END IF;

  SELECT * INTO v_encounter_row
    FROM gm_combat.encounters WHERE room_id=v_room_id AND encounter_id=v_encounter;
  v_attack_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room_id,v_encounter_row.world_id,v_encounter_row.campaign_id,
    v_encounter_row.encounter_id,v_encounter_row.revision,
    v_user_two,v_player_two,
    '65000000-0000-4000-8000-000000000051',
    '66000000-0000-4000-8000-000000000051',
    '67000000-0000-4000-8000-000000000051',
    'valor-extra-attack-1:'||v_attack_receipt_id::text,
    'sha256:'||repeat('c',64),v_attack_receipt_id
  );
  IF v_attack_apply->>'status'<>'committed'
     OR v_attack_apply->'combat_result'->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_EXTRA_ATTACK_FIRST_OWNER_REJECTED: %',v_attack_apply;
  END IF;
  SELECT attack_action_attacks_total,attack_action_attacks_remaining
    INTO v_attack_action_total,v_attack_action_remaining
    FROM gm_combat.turn_economy
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  IF v_attack_action_total<>2 OR v_attack_action_remaining<>1 THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_EXTRA_ATTACK_FIRST_BUDGET_INVALID: total=% remaining=%',
      v_attack_action_total,v_attack_action_remaining;
  END IF;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Cesaret Koleji ikinci Ek Saldırı.'||E'\n'||
    '[[SALDIRI_ISTEGI:'||v_player_two::text||':'||v_player_one::text||
    ':weapon-greatsword-001:normal]]','party');
  v_attack:=public.s02_roll_gm_weapon_attack_v1(v_room_code,v_invite_key,0);
  v_attack_receipt_id:=(v_attack->>'receipt_id')::uuid;
  IF v_attack_receipt_id IS NULL
     OR v_attack->'result'->>'attack_action_attacks_total'<>'2' THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_EXTRA_ATTACK_SECOND_RECEIPT_INVALID: %',v_attack;
  END IF;

  SELECT * INTO v_encounter_row
    FROM gm_combat.encounters WHERE room_id=v_room_id AND encounter_id=v_encounter;
  v_attack_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room_id,v_encounter_row.world_id,v_encounter_row.campaign_id,
    v_encounter_row.encounter_id,v_encounter_row.revision,
    v_user_two,v_player_two,
    '65000000-0000-4000-8000-000000000052',
    '66000000-0000-4000-8000-000000000052',
    '67000000-0000-4000-8000-000000000052',
    'valor-extra-attack-2:'||v_attack_receipt_id::text,
    'sha256:'||repeat('d',64),v_attack_receipt_id
  );
  IF v_attack_apply->>'status'<>'committed'
     OR v_attack_apply->'combat_result'->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_EXTRA_ATTACK_SECOND_OWNER_REJECTED: %',v_attack_apply;
  END IF;
  SELECT attack_action_attacks_total,attack_action_attacks_remaining
    INTO v_attack_action_total,v_attack_action_remaining
    FROM gm_combat.turn_economy
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  IF v_attack_action_total<>2 OR v_attack_action_remaining<>0 THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_EXTRA_ATTACK_SECOND_BUDGET_INVALID: total=% remaining=%',
      v_attack_action_total,v_attack_action_remaining;
  END IF;

  v_caught:=false;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Cesaret Koleji üçüncü saldırı denemesi.'||E'\n'||
    '[[SALDIRI_ISTEGI:'||v_player_two::text||':'||v_player_one::text||
    ':weapon-greatsword-001:normal]]','party');
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1(v_room_code,v_invite_key,0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_ACTION_ALREADY_USED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN RAISE EXCEPTION 'S02_BARD_VALOR_EXTRA_ATTACK_THIRD_ATTACK_ACCEPTED'; END IF;
  IF (SELECT count(*) FROM gm_s02.receipts
       WHERE room_id=v_room_id AND member_id=v_player_two
         AND result->>'encounter_id'=v_encounter::text
         AND result->>'weapon_instance_id'='weapon-greatsword-001'
         AND result->>'roll_kind'='weapon_attack')
       <>v_valor_attack_count_before+2 THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_EXTRA_ATTACK_REJECTED_ROLL_CREATED_RECEIPT';
  END IF;

  -- College of Valor Battle Magic (PHB 2014): after the V5 Spell Cast
  -- Owner commits an action-time Bard spell, one weapon attack is available
  -- as a bonus action. A bare action_used flag must not unlock it.
  v_bard_sheet:=jsonb_set(v_bard_sheet,'{level}','14'::jsonb,true);
  v_bard_sheet:=jsonb_set(v_bard_sheet,'{subclass}',to_jsonb('Cesaret Koleji'::text),true);
  v_bard_sheet:=jsonb_set(v_bard_sheet,'{subclassName}',to_jsonb('Cesaret Koleji'::text),true);
  UPDATE public.dnd_players SET character=v_bard_sheet
   WHERE id=v_player_two AND room_id=v_room_id AND role='player';
  UPDATE gm_s02.bindings SET approved_sheet=v_bard_sheet
   WHERE room_id=v_room_id AND member_id=v_player_two;
  SELECT revision INTO v_binding_revision
    FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND approved_sheet IS NOT NULL AND approved_revision=revision;
  IF v_binding_revision IS NULL
     OR NOT gm_s02.bard_has_valor_battle_magic_2014(v_bard_sheet) THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_BATTLE_MAGIC_LEVEL_OR_SUBCLASS_INVALID';
  END IF;
  UPDATE gm_combat.combatant_states
     SET sheet_snapshot=v_bard_sheet,source_revision=v_binding_revision,
         conditions='[]'::jsonb,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_VALOR_BATTLE_MAGIC_COMBATANT_SYNC_FAILED'; END IF;

  UPDATE gm_combat.encounters
     SET initiative_state=jsonb_set(initiative_state,'{current_actor_id}',to_jsonb(v_player_two::text),true),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  -- Simulate the consumed action from an unsuccessful/unrelated action first:
  -- action_spell_cast=false must not unlock Battle Magic.
  UPDATE gm_combat.turn_economy
     SET actor_id=v_player_two::text,action_used=true,bonus_action_used=false,
         action_spell_cast=false,
         attack_action_attacks_total=1,attack_action_attacks_remaining=0,
         attack_action_loading_weapon_ids=ARRAY[]::text[],
         attack_action_weapon_instance_ids=ARRAY[]::text[],
         two_weapon_attack_eligible=false,attack_action_weapon_instance_id=NULL,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_VALOR_BATTLE_MAGIC_TURN_FIXTURE_MISSING'; END IF;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","sub":"71000000-0000-4000-8000-000000000002","is_anonymous":false}',true);

  SELECT count(*) INTO v_battle_magic_receipt_count_before
    FROM gm_s02.receipts
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND result->>'encounter_id'=v_encounter::text
     AND result->>'weapon_instance_id'='weapon-greatsword-001'
     AND result->>'roll_kind'='weapon_attack';
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Savaş Büyüsü kilit testi: eylem büyüsü harcanmadı.'||E'\n'||
    '[[SALDIRI_ISTEGI:'||v_player_two::text||':'||v_player_one::text||
    ':weapon-greatsword-001:normal]]','party');
  v_caught:=false;
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1(v_room_code,v_invite_key,0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_ACTION_ALREADY_USED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_BATTLE_MAGIC_UNLOCKED_WITHOUT_ACTION_SPELL';
  END IF;
  IF (SELECT count(*) FROM gm_s02.receipts
       WHERE room_id=v_room_id AND member_id=v_player_two
         AND result->>'encounter_id'=v_encounter::text
         AND result->>'weapon_instance_id'='weapon-greatsword-001'
         AND result->>'roll_kind'='weapon_attack')<>v_battle_magic_receipt_count_before THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_BATTLE_MAGIC_REJECTED_ROLL_CREATED_RECEIPT';
  END IF;

  -- This is the server-owned state written by gm_v5_cast_spell_v1 only after
  -- an action-time Bard spell has been committed by the atomic Spell Owner.
  UPDATE gm_combat.turn_economy
     SET action_spell_cast=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_VALOR_BATTLE_MAGIC_SPELL_ACTION_STATE_MISSING'; END IF;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Savaş Büyüsü: eylem büyüsü başarıyla uygulandıktan sonraki bonus saldırı.'||E'\n'||
    '[[SALDIRI_ISTEGI:'||v_player_two::text||':'||v_player_one::text||
    ':weapon-greatsword-001:normal]]','party');
  v_attack:=public.s02_roll_gm_weapon_attack_v1(v_room_code,v_invite_key,0);
  v_attack_receipt_id:=(v_attack->>'receipt_id')::uuid;
  IF v_attack_receipt_id IS NULL
     OR v_attack->'result'->>'bonus_action_attack'<>'true'
     OR v_attack->'result'->>'action_cost'<>'bonus_action'
     OR v_attack->'result'->>'bonus_action_attack_source'<>'valor_battle_magic'
     OR v_attack->'result'->>'attack_action_attacks_total'<>'0'
     OR v_attack->'result'->>'weapon_loading'<>'false' THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_BATTLE_MAGIC_RECEIPT_INVALID: %',v_attack;
  END IF;

  SELECT * INTO v_encounter_row
    FROM gm_combat.encounters WHERE room_id=v_room_id AND encounter_id=v_encounter;
  v_attack_apply:=public.gm_v5_apply_s02_weapon_attack_receipt_v1(
    v_room_id,v_encounter_row.world_id,v_encounter_row.campaign_id,
    v_encounter_row.encounter_id,v_encounter_row.revision,
    v_user_two,v_player_two,
    '65000000-0000-4000-8000-000000000061',
    '66000000-0000-4000-8000-000000000061',
    '67000000-0000-4000-8000-000000000061',
    'valor-battle-magic:'||v_attack_receipt_id::text,
    'sha256:'||repeat('e',64),v_attack_receipt_id
  );
  IF v_attack_apply->>'status'<>'committed'
     OR v_attack_apply->'combat_result'->>'status'<>'committed' THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_BATTLE_MAGIC_OWNER_REJECTED: %',v_attack_apply;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_combat.turn_economy
     WHERE room_id=v_room_id AND encounter_id=v_encounter AND actor_id=v_player_two::text
       AND action_used=true AND action_spell_cast=true AND bonus_action_used=true
       AND attack_action_attacks_remaining=0
  ) THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_BATTLE_MAGIC_BONUS_ACTION_NOT_CONSUMED';
  END IF;

  v_caught:=false;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Savaş Büyüsü ikinci bonus saldırı kilidi.'||E'\n'||
    '[[SALDIRI_ISTEGI:'||v_player_two::text||':'||v_player_one::text||
    ':weapon-greatsword-001:normal]]','party');
  BEGIN
    PERFORM public.s02_roll_gm_weapon_attack_v1(v_room_code,v_invite_key,0);
  EXCEPTION WHEN OTHERS THEN
    v_caught:=SQLERRM='S02_ATTACK_ACTION_ALREADY_USED';
    IF NOT v_caught THEN RAISE; END IF;
  END;
  IF NOT v_caught THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_BATTLE_MAGIC_ALLOWED_SECOND_BONUS_ATTACK';
  END IF;
  IF (SELECT count(*) FROM gm_s02.receipts
       WHERE room_id=v_room_id AND member_id=v_player_two
         AND result->>'encounter_id'=v_encounter::text
         AND result->>'weapon_instance_id'='weapon-greatsword-001'
         AND result->>'roll_kind'='weapon_attack')<>v_battle_magic_receipt_count_before+1 THEN
    RAISE EXCEPTION 'S02_BARD_VALOR_BATTLE_MAGIC_SECOND_ATTACK_CREATED_RECEIPT';
  END IF;

  IF (SELECT count(*) FROM gm_s02.bard_combat_inspiration_receipts_2014
       WHERE room_id=v_room_id AND member_id=v_player_one)<>2 THEN
    RAISE EXCEPTION 'S02_BARD_COMBAT_INSPIRATION_RECEIPT_COUNT_INVALID';
  END IF;

  -- A level-5 Bard regains all Inspiration uses after the party-approved short rest.
  UPDATE gm_combat.encounters
     SET status='ended',
         initiative_state=jsonb_set(initiative_state,'{status}','"ended"'::jsonb,true),
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND encounter_id=v_encounter;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES
  (v_room_id,v_turn_no,v_player_one,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','request','id',v_rest_id,'kind','short',
      'requesterId',v_player_one::text
    )::text||']]','party'),
  (v_room_id,v_turn_no,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','approve','requestId',v_rest_id,
      'playerId',v_player_two::text
    )::text||']]','party'),
  (v_room_id,v_turn_no,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','applied','requestId',v_rest_id,
      'playerId',v_player_two::text,'hitDiceCount',0
    )::text||']]','party');

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  v_rest:=public.s02_apply_class_feature_rest_v1(v_room_code,v_invite_key,v_rest_id);
  IF v_rest->>'status'<>'committed'
     OR v_rest->>'feature_key'<>'bardic_inspiration'
     OR (v_rest->>'uses_remaining')::integer<>3
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room_id AND member_id=v_player_two
            AND feature_key='bardic_inspiration')<>3
     OR (SELECT character->'classResources'->'bard.bardic_inspiration'->>'current'
          FROM public.dnd_players WHERE id=v_player_two)<>'3'
     OR (SELECT last_rest_request_id FROM gm_s02.class_feature_resources
          WHERE room_id=v_room_id AND member_id=v_player_two
            AND feature_key='bardic_inspiration')<>v_rest_id THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_SHORT_REST_RESET_FAILED: %',v_rest;
  END IF;

  -- Song of Rest: the Bard opts into a short-rest performance once, then
  -- every party member who spends at least one Hit Die receives one extra die.
  IF gm_s02.bard_expertise_limit_2014(2)<>0
     OR gm_s02.bard_expertise_limit_2014(3)<>2
     OR gm_s02.bard_expertise_limit_2014(9)<>2
     OR gm_s02.bard_expertise_limit_2014(10)<>4
     OR gm_s02.bard_expertise_limit_2014(20)<>4 THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_SCALING_INVALID';
  END IF;

  IF gm_s02.bard_jack_of_all_trades_bonus_2014(
       jsonb_build_object('class','Bard','level',2),NULL,'GM_REQUEST:ZAR_ISTEGI|pc|int|12|kontrol|'
     )<>1
     OR gm_s02.bard_jack_of_all_trades_bonus_2014(
       jsonb_build_object('class','Bard','level',5),NULL,'GM_REQUEST:ZAR_ISTEGI|pc|int|12|kontrol|'
     )<>1
     OR gm_s02.bard_jack_of_all_trades_bonus_2014(
       jsonb_build_object('class','Bard','level',9),NULL,'GM_REQUEST:ZAR_ISTEGI|pc|int|12|kontrol|'
     )<>2
     OR gm_s02.bard_jack_of_all_trades_bonus_2014(
       jsonb_build_object('class','Bard','level',13),NULL,'GM_REQUEST:ZAR_ISTEGI|pc|int|12|kontrol|'
     )<>2
     OR gm_s02.bard_jack_of_all_trades_bonus_2014(
       jsonb_build_object('class','Bard','level',17),NULL,'GM_REQUEST:ZAR_ISTEGI|pc|int|12|kontrol|'
     )<>3
     OR gm_s02.bard_jack_of_all_trades_bonus_2014(
       jsonb_build_object('class','Bard','level',5,'s02SkillRanks',jsonb_build_object('arcana',1)),
       'arcana','GM_REQUEST:ZAR_ISTEGI|pc|int|12|kontrol|'
     )<>0
     OR gm_s02.bard_jack_of_all_trades_bonus_2014(
       jsonb_build_object('class','Bard','level',5),'arcana','GM_REQUEST:ZAR_ISTEGI|pc|dex|12|kurtarma|'
     )<>0 THEN
    RAISE EXCEPTION 'S02_BARD_JACK_OF_ALL_TRADES_SCALING_INVALID';
  END IF;

  IF gm_s02.bard_song_of_rest_die_faces_2014(2)<>6
     OR gm_s02.bard_song_of_rest_die_faces_2014(8)<>6
     OR gm_s02.bard_song_of_rest_die_faces_2014(9)<>8
     OR gm_s02.bard_song_of_rest_die_faces_2014(13)<>10
     OR gm_s02.bard_song_of_rest_die_faces_2014(17)<>12 THEN
    RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_SCALING_INVALID';
  END IF;

  -- Make both party members low on HP with a valid five-die d8 pool.
  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)||jsonb_build_object(
       'class','Rogue','level',5,'hp',1,'maxHp',50,'hitDie',8,
       'hitDice',jsonb_build_object('d8',5),'hitDiceSpent',0,
       'abilityScores',coalesce(character->'abilityScores','{}'::jsonb)||jsonb_build_object('con',10),
       'inventoryState',coalesce(character->'inventoryState','{}'::jsonb)||jsonb_build_object('hitDiceSpent',0)
     )
   WHERE id=v_player_one AND room_id=v_room_id AND role='player';
  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)||jsonb_build_object(
       'class','Bard','level',5,'hp',1,'maxHp',50,'hitDie',8,
       'hitDice',jsonb_build_object('d8',5),'hitDiceSpent',0,
       'abilityScores',coalesce(character->'abilityScores','{}'::jsonb)||jsonb_build_object('con',10),
       'inventoryState',coalesce(character->'inventoryState','{}'::jsonb)||jsonb_build_object('hitDiceSpent',0)
     )
   WHERE id=v_player_two AND room_id=v_room_id AND role='player';
  SELECT character INTO v_target_sheet FROM public.dnd_players WHERE id=v_player_one;
  SELECT character INTO v_bard_sheet FROM public.dnd_players WHERE id=v_player_two;
  UPDATE gm_s02.bindings SET approved_sheet=v_target_sheet
   WHERE room_id=v_room_id AND member_id=v_player_one;
  UPDATE gm_s02.bindings SET approved_sheet=v_bard_sheet
   WHERE room_id=v_room_id AND member_id=v_player_two;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES
  (v_room_id,v_turn_no,v_player_one,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','request','id',v_song_rest_id,'kind','short',
      'requesterId',v_player_one::text
    )::text||']]','party'),
  (v_room_id,v_turn_no,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','approve','requestId',v_song_rest_id,
      'playerId',v_player_two::text
    )::text||']]','party'),
  (v_room_id,v_turn_no,v_player_one,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','applied','requestId',v_song_rest_id,
      'playerId',v_player_one::text,'hitDiceCount',1
    )::text||']]','party'),
  (v_room_id,v_turn_no,v_player_two,'action',
    '[[GM_REST_V1:'||jsonb_build_object(
      'version',1,'action','applied','requestId',v_song_rest_id,
      'playerId',v_player_two::text,'hitDiceCount',1
    )::text||']]','party');

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  v_song:=public.s02_bard_song_of_rest_perform_v1(
    v_room_code,v_invite_key,v_song_rest_id,v_song_request_id
  );
  IF v_song->>'status'<>'committed'
     OR v_song->'result'->>'die'<>'d6'
     OR (v_song->'result'->>'die_faces')::integer<>6 THEN
    RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_PERFORMANCE_INVALID: %',v_song;
  END IF;
  v_song_duplicate:=public.s02_bard_song_of_rest_perform_v1(
    v_room_code,v_invite_key,v_song_rest_id,v_song_request_id
  );
  IF v_song_duplicate->>'status'<>'duplicate'
     OR v_song_duplicate->>'receipt_id'<>v_song->>'receipt_id' THEN
    RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_REPLAY_INVALID: %',v_song_duplicate;
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_user_one::text,true);
  v_rest_target:=public.s02_apply_class_feature_rest_v1(
    v_room_code,v_invite_key,v_song_rest_id
  );
  IF v_rest_target->>'status'<>'committed'
     OR v_rest_target->'song_of_rest' IS NULL
     OR v_rest_target->'song_of_rest'='null'::jsonb
     OR (v_rest_target->'song_of_rest'->>'roll')::integer NOT BETWEEN 1 AND 6
     OR (v_rest_target->'song_of_rest'->>'healing')::integer
          <> (v_rest_target->'song_of_rest'->>'roll')::integer
     OR (v_rest_target->>'hit_dice_spent_after')::integer<>1
     OR (v_rest_target->>'hp_after')::integer<=1 THEN
    RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_TARGET_HEALING_FAILED: %',v_rest_target;
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  v_rest_bard:=public.s02_apply_class_feature_rest_v1(
    v_room_code,v_invite_key,v_song_rest_id
  );
  IF v_rest_bard->>'status'<>'committed'
     OR v_rest_bard->'song_of_rest' IS NULL
     OR v_rest_bard->'song_of_rest'='null'::jsonb
     OR (v_rest_bard->'song_of_rest'->>'roll')::integer NOT BETWEEN 1 AND 6
     OR (v_rest_bard->>'hit_dice_spent_after')::integer<>1
     OR (v_rest_bard->>'hp_after')::integer<=1 THEN
    RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_BARD_HEALING_FAILED: %',v_rest_bard;
  END IF;

  IF (SELECT (character->>'hp')::integer FROM public.dnd_players WHERE id=v_player_one)
       <> (v_rest_target->>'hp_after')::integer THEN
    RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_TARGET_HP_NOT_COMMITTED';
  END IF;
  IF (SELECT (character->>'hp')::integer FROM public.dnd_players WHERE id=v_player_two)
       <> (v_rest_bard->>'hp_after')::integer THEN
    RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_BARD_HP_NOT_COMMITTED';
  END IF;

  -- Superior Inspiration: at Bard level 20, an initiative roll with zero
  -- remaining uses atomically restores one use and mirrors it to the sheet.
  UPDATE public.dnd_players
     SET character=coalesce(character,'{}'::jsonb)||jsonb_build_object(
       'level','20',
       'bardExpertiseSkills',jsonb_build_array('arcana','history','religion','performance')
     )
   WHERE id=v_player_two AND room_id=v_room_id AND role='player';
  PERFORM public.s02_approve_sheet(
    v_room_code,v_gm_key,v_player_two,
    jsonb_build_object('arcana',2,'history',2,'religion',2,'performance',2)
  );
  SELECT revision INTO v_binding_revision
    FROM gm_s02.bindings
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND approved_sheet IS NOT NULL AND approved_revision=revision;
  IF v_binding_revision IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_SUPERIOR_INSPIRATION_APPROVAL_INVALID';
  END IF;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=0,source_revision=v_binding_revision,
         updated_at=clock_timestamp()
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND feature_key='bardic_inspiration';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_BARD_SUPERIOR_INSPIRATION_RESOURCE_FIXTURE_MISSING';
  END IF;
  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),
       '{classResources,bard.bardic_inspiration,current}','0'::jsonb,true
     )
   WHERE id=v_player_two AND room_id=v_room_id AND role='player';

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claims','{"role":"authenticated","is_anonymous":false}',true);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room_id,v_turn_no-1,NULL,'gm',
    'Üstün Esin inisiyatif sınaması.'||E'\n'||
    '[[INISIYATIF_ISTEGI:'||v_player_two::text||']]','party');
  v_superior:=public.s02_roll_gm_request(
    v_room_code,v_invite_key,'dex','initiative',0
  );
  IF v_superior->'superior_inspiration'->>'status'<>'recovered'
     OR v_superior->'result'->>'superior_inspiration_recovered'<>'true'
     OR (v_superior->'superior_inspiration'->'result'->>'recovered_uses')::integer<>1
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room_id AND member_id=v_player_two
            AND feature_key='bardic_inspiration')<>1
     OR (SELECT character->'classResources'->'bard.bardic_inspiration'->>'current'
          FROM public.dnd_players WHERE id=v_player_two)<>'1' THEN
    RAISE EXCEPTION 'S02_BARD_SUPERIOR_INSPIRATION_NOT_RECOVERED: %',v_superior;
  END IF;
  SELECT permit_id INTO v_superior_permit
    FROM gm_s02.roll_requests
   WHERE room_id=v_room_id AND member_id=v_player_two
     AND request_kind='initiative'
     AND rpc_result->>'receipt_id'=v_superior->>'receipt_id'
   ORDER BY created_at DESC LIMIT 1;
  IF v_superior_permit IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_SUPERIOR_INSPIRATION_PERMIT_NOT_FOUND';
  END IF;
  v_superior_duplicate:=gm_s02.bard_superior_inspiration_recover_2014(
    v_room_id,v_player_two,v_superior_permit
  );
  IF v_superior_duplicate->>'status'<>'duplicate'
     OR v_superior_duplicate->>'receipt_id'<>v_superior->'superior_inspiration'->>'receipt_id'
     OR (SELECT uses_remaining FROM gm_s02.class_feature_resources
          WHERE room_id=v_room_id AND member_id=v_player_two
            AND feature_key='bardic_inspiration')<>1 THEN
    RAISE EXCEPTION 'S02_BARD_SUPERIOR_INSPIRATION_REPLAY_INVALID: %',v_superior_duplicate;
  END IF;
  IF (SELECT count(*) FROM gm_s02.bard_superior_inspiration_receipts_2014
       WHERE room_id=v_room_id AND member_id=v_player_two
         AND permit_id=v_superior_permit)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_SUPERIOR_INSPIRATION_DUPLICATE_RECEIPT_CREATED';
  END IF;

END;
$bardic_inspiration$;
