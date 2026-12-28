-- Server-authoritative D&D 5e 2014 armor roll restrictions.
-- Runs only in the disposable PostgreSQL 17 S-02 fixture.
BEGIN;

DO $armor_rolls$
DECLARE
  v_room_id uuid := '10000000-0000-4000-8000-000000000001';
  v_player_two uuid := '20000000-0000-4000-8000-000000000002';
  v_user_two uuid := '71000000-0000-4000-8000-000000000002';
  v_character jsonb;
  v_state jsonb;
  v_roll jsonb;
  v_message_id bigint;
  v_caught boolean;
  v_read jsonb;
  v_dice jsonb;
  v_natural integer;
BEGIN
  IF to_regprocedure('gm_s02.character_armor_rule_state(jsonb)') IS NULL
     OR to_regprocedure('gm_s02.character_armor_roll_disadvantage(jsonb,text,text)') IS NULL THEN
    RAISE EXCEPTION 'S02_ARMOR_RULE_HELPERS_MISSING';
  END IF;

  -- A wizard wearing padded armor and carrying a shield is proficient in neither.
  UPDATE public.dnd_players
     SET character = character
       || jsonb_build_object(
         'class','Wizard',
         'inventoryState',jsonb_build_object(
           'version',1,
           'currency',jsonb_build_object('cp',0,'sp',0,'ep',0,'gp',0,'pp',0),
           'items',jsonb_build_array(
             jsonb_build_object(
               'instanceId','armor-rule-test-padded','catalogId','phb:dolgu-zirh',
               'name','Dolgu Zırh','quantity',1,'equippedSlot','armor',
               'snapshot',jsonb_build_object(
                 'id','phb:dolgu-zirh','name','Dolgu Zırh','category','armor',
                 'armorType','Hafif','stealthDisadvantage',true
               )
             ),
             jsonb_build_object(
               'instanceId','armor-rule-test-shield','catalogId','phb:kalkan',
               'name','Kalkan','quantity',1,'equippedSlot','shield',
               'snapshot',jsonb_build_object('id','phb:kalkan','name','Kalkan','category','shield','ac',2)
             )
           )
         )
       )
   WHERE id=v_player_two AND room_id=v_room_id;

  SELECT character INTO v_character
    FROM public.dnd_players WHERE id=v_player_two AND room_id=v_room_id;
  v_state := gm_s02.character_armor_rule_state(v_character);
  IF v_state->>'armor_proficient'<>'false'
     OR v_state->>'shield_proficient'<>'false'
     OR v_state->>'spellcasting_blocked'<>'true'
     OR NOT gm_s02.character_armor_roll_disadvantage(v_character,'dex','stealth')
     OR NOT gm_s02.character_armor_roll_disadvantage(v_character,'str','athletics')
     OR gm_s02.character_armor_roll_disadvantage(v_character,'wis','perception') THEN
    RAISE EXCEPTION 'S02_UNTRAINED_ARMOR_RULE_STATE_INVALID: %',v_state;
  END IF;

  -- Roll mode is derived by the server for Dexterity/Stealth, Strength/Athletics
  -- and Constitution-independent checks. The player cannot submit a mode flag.
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (
    v_room_id,0,NULL,'gm',
    'Kıyıdaki izleri araştır.' || E'\n' ||
    '[[ZAR_ISTEGI:' || v_player_two::text || ':dex:15:kontrol:stealth]]' || E'\n' ||
    '[[ZAR_ISTEGI:' || v_player_two::text || ':str:15:kontrol:athletics]]' || E'\n' ||
    '[[ZAR_ISTEGI:' || v_player_two::text || ':dex:15:kurtarma]]' || E'\n' ||
    '[[ZAR_ISTEGI:' || v_player_two::text || ':str:15:kurtarma]]' || E'\n' ||
    '[[ZAR_ISTEGI:' || v_player_two::text || ':con:15:kurtarma]]' || E'\n' ||
    '[[ZAR_ISTEGI:' || v_player_two::text || ':wis:15:kontrol:perception]]',
    'party'
  )
  RETURNING id INTO v_message_id;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);

  v_roll := public.s02_roll_gm_request(
    'GME2E01','fixture-invite-key-not-a-secret','dex','check',0
  );
  IF v_roll->'result'->>'armor_rule_disadvantage'<>'true'
     OR jsonb_array_length(v_roll->'result'->'dice')<>2 THEN
    RAISE EXCEPTION 'S02_UNTRAINED_ARMOR_DEX_ROLL_NOT_DISADVANTAGED: %',v_roll;
  END IF;

  v_roll := public.s02_roll_gm_request(
    'GME2E01','fixture-invite-key-not-a-secret','str','check',1
  );
  IF v_roll->'result'->>'armor_rule_disadvantage'<>'true'
     OR jsonb_array_length(v_roll->'result'->'dice')<>2 THEN
    RAISE EXCEPTION 'S02_UNTRAINED_ARMOR_STR_ROLL_NOT_DISADVANTAGED: %',v_roll;
  END IF;

  v_roll := public.s02_roll_gm_request(
    'GME2E01','fixture-invite-key-not-a-secret','dex','check',2
  );
  IF v_roll->'result'->>'armor_rule_disadvantage'<>'true'
     OR jsonb_array_length(v_roll->'result'->'dice')<>2 THEN
    RAISE EXCEPTION 'S02_UNTRAINED_ARMOR_DEX_SAVING_THROW_NOT_DISADVANTAGED: %',v_roll;
  END IF;

  v_roll := public.s02_roll_gm_request(
    'GME2E01','fixture-invite-key-not-a-secret','str','check',3
  );
  IF v_roll->'result'->>'armor_rule_disadvantage'<>'true'
     OR jsonb_array_length(v_roll->'result'->'dice')<>2 THEN
    RAISE EXCEPTION 'S02_UNTRAINED_ARMOR_STR_SAVING_THROW_NOT_DISADVANTAGED: %',v_roll;
  END IF;

  v_roll := public.s02_roll_gm_request(
    'GME2E01','fixture-invite-key-not-a-secret','con','check',4
  );
  IF v_roll->'result'->>'armor_rule_disadvantage'<>'false'
     OR jsonb_array_length(v_roll->'result'->'dice')<>1 THEN
    RAISE EXCEPTION 'S02_UNTRAINED_ARMOR_WRONG_ABILITY_WAS_PENALIZED: %',v_roll;
  END IF;

  -- A proficient Rogue may wear padded armor without an armor-proficiency penalty,
  -- but still has Stealth disadvantage until the Mithral effect removes it.
  UPDATE public.dnd_players
     SET character = character || jsonb_build_object(
       'class','Rogue',
       'inventoryState',jsonb_build_object(
         'version',1,
         'items',jsonb_build_array(
           jsonb_build_object(
             'instanceId','armor-rule-test-rogue-padded','catalogId','phb:dolgu-zirh',
             'name','Dolgu Zırh','quantity',1,'equippedSlot','armor',
             'snapshot',jsonb_build_object(
               'id','phb:dolgu-zirh','name','Dolgu Zırh','category','armor',
               'armorType','Hafif','stealthDisadvantage',true
             )
           )
         )
       )
     )
   WHERE id=v_player_two AND room_id=v_room_id;
  SELECT character INTO v_character
    FROM public.dnd_players WHERE id=v_player_two AND room_id=v_room_id;
  v_state := gm_s02.character_armor_rule_state(v_character);
  IF v_state->>'armor_proficient'<>'true'
     OR v_state->>'spellcasting_blocked'<>'false'
     OR v_state->>'stealth_disadvantage'<>'true'
     OR gm_s02.character_armor_roll_disadvantage(v_character,'str','athletics')
     OR NOT gm_s02.character_armor_roll_disadvantage(v_character,'dex','stealth') THEN
    RAISE EXCEPTION 'S02_ROGUE_ARMOR_STEALTH_RULE_STATE_INVALID: %',v_state;
  END IF;

  UPDATE public.dnd_players
     SET character = jsonb_set(
       character,'{inventoryState,items,0,appliedEffects}',
       '{"noStealthDisadvantage":true}'::jsonb,true
     )
   WHERE id=v_player_two AND room_id=v_room_id;
  SELECT character INTO v_character
    FROM public.dnd_players WHERE id=v_player_two AND room_id=v_room_id;
  v_state := gm_s02.character_armor_rule_state(v_character);
  IF v_state->>'stealth_disadvantage'<>'false'
     OR gm_s02.character_armor_roll_disadvantage(v_character,'dex','stealth') THEN
    RAISE EXCEPTION 'S02_MITHRAL_STEALTH_EXCEPTION_NOT_APPLIED: %',v_state;
  END IF;

  -- A shield alone still imposes the penalty for an untrained Wizard.
  UPDATE public.dnd_players
     SET character = character || jsonb_build_object(
       'class','Wizard',
       'inventoryState',jsonb_build_object(
         'version',1,
         'items',jsonb_build_array(
           jsonb_build_object(
             'instanceId','armor-rule-test-shield-only','catalogId','phb:kalkan',
             'name','Kalkan','quantity',1,'equippedSlot','shield',
             'snapshot',jsonb_build_object('id','phb:kalkan','name','Kalkan','category','shield','ac',2)
           )
         )
       )
     )
   WHERE id=v_player_two AND room_id=v_room_id;
  SELECT character INTO v_character
    FROM public.dnd_players WHERE id=v_player_two AND room_id=v_room_id;
  v_state := gm_s02.character_armor_rule_state(v_character);
  IF v_state->>'untrained_shield'<>'true'
     OR v_state->>'spellcasting_blocked'<>'true'
     OR NOT gm_s02.character_armor_roll_disadvantage(v_character,'dex','acrobatics') THEN
    RAISE EXCEPTION 'S02_SHIELD_ONLY_NONPROFICIENCY_NOT_APPLIED: %',v_state;
  END IF;

  RAISE NOTICE 'PASS: S-02 derives armor/shield proficiency penalties, Stealth disadvantage, Mithral exception and spellcasting block from persisted equipment.';

  -- "All armor" proficiency does not silently grant shield proficiency.
  UPDATE public.dnd_players
     SET character = character || jsonb_build_object(
       'class','Wizard',
       'armorProficiencies',jsonb_build_array('tüm zırhlar'),
       'classArmorProficiencies','[]'::jsonb,
       'inventoryState',jsonb_build_object(
         'version',1,
         'items',jsonb_build_array(jsonb_build_object(
           'instanceId','armor-rule-test-all-armor-not-shield',
           'name','Kalkan','quantity',1,'equippedSlot','shield',
           'snapshot',jsonb_build_object('category','shield','ac',2)
         ))
       )
     )
   WHERE id=v_player_two AND room_id=v_room_id;
  SELECT character INTO v_character
    FROM public.dnd_players WHERE id=v_player_two AND room_id=v_room_id;
  v_state := gm_s02.character_armor_rule_state(v_character);
  IF v_state->>'shield_proficient'<>'false'
     OR v_state->>'spellcasting_blocked'<>'true' THEN
    RAISE EXCEPTION 'S02_ALL_ARMOR_PROFICIENCY_GRANTED_SHIELD: %',v_state;
  END IF;

  -- An explicit shield proficiency is recognized independently.
  UPDATE public.dnd_players
     SET character = jsonb_set(character,'{armorProficiencies}','["kalkan"]'::jsonb,true)
   WHERE id=v_player_two AND room_id=v_room_id;
  SELECT character INTO v_character
    FROM public.dnd_players WHERE id=v_player_two AND room_id=v_room_id;
  v_state := gm_s02.character_armor_rule_state(v_character);
  IF v_state->>'shield_proficient'<>'true'
     OR v_state->>'spellcasting_blocked'<>'false' THEN
    RAISE EXCEPTION 'S02_EXPLICIT_SHIELD_PROFICIENCY_NOT_RECOGNIZED: %',v_state;
  END IF;

  -- Unknown armor classification must fail closed for spell and roll safety.
  UPDATE public.dnd_players
     SET character = character || jsonb_build_object(
       'inventoryState',jsonb_build_object(
         'version',1,
         'items',jsonb_build_array(jsonb_build_object(
           'instanceId','armor-rule-test-unknown','name','Bilinmeyen Zırh',
           'quantity',1,'equippedSlot','armor',
           'snapshot',jsonb_build_object('category','armor','armorType','özel')
         ))
       )
     )
   WHERE id=v_player_two AND room_id=v_room_id;
  SELECT character INTO v_character
    FROM public.dnd_players WHERE id=v_player_two AND room_id=v_room_id;
  v_state := gm_s02.character_armor_rule_state(v_character);
  IF v_state->>'untrained_armor'<>'true'
     OR v_state->>'spellcasting_blocked'<>'true' THEN
    RAISE EXCEPTION 'S02_UNKNOWN_ARMOR_DID_NOT_FAIL_CLOSED: %',v_state;
  END IF;

  -- An explicit light-armor proficiency must not accidentally grant medium armor.
  UPDATE public.dnd_players
     SET character = character || jsonb_build_object(
       'class','Wizard',
       'armorProficiencies',jsonb_build_array('light armor'),
       'classArmorProficiencies','[]'::jsonb,
       'inventoryState',jsonb_build_object(
         'version',1,
         'items',jsonb_build_array(jsonb_build_object(
           'instanceId','armor-rule-test-medium','name','Göğüs Zırhı',
           'quantity',1,'equippedSlot','armor',
           'snapshot',jsonb_build_object('category','armor','armorType','Orta')
         ))
       )
     )
   WHERE id=v_player_two AND room_id=v_room_id;
  SELECT character INTO v_character
    FROM public.dnd_players WHERE id=v_player_two AND room_id=v_room_id;
  v_state := gm_s02.character_armor_rule_state(v_character);
  IF v_state->>'armor_proficient'<>'false'
     OR v_state->>'spellcasting_blocked'<>'true' THEN
    RAISE EXCEPTION 'S02_LIGHT_PROFICIENCY_GRANTED_MEDIUM_ARMOR: %',v_state;
  END IF;

  -- The same explicit proficiency correctly grants light armor.
  UPDATE public.dnd_players
     SET character = jsonb_set(
       character,'{inventoryState,items,0,snapshot,armorType}','"Hafif"'::jsonb,true
     )
   WHERE id=v_player_two AND room_id=v_room_id;
  SELECT character INTO v_character
    FROM public.dnd_players WHERE id=v_player_two AND room_id=v_room_id;
  v_state := gm_s02.character_armor_rule_state(v_character);
  IF v_state->>'armor_proficient'<>'true'
     OR v_state->>'spellcasting_blocked'<>'false' THEN
    RAISE EXCEPTION 'S02_LIGHT_PROFICIENCY_DID_NOT_GRANT_LIGHT_ARMOR: %',v_state;
  END IF;

  -- The receipt validator accepts only mathematically valid D20 modes.
  IF NOT gm_s02.valid_d20_roll_result(
       jsonb_build_object(
         'dice',jsonb_build_array(4,17),'natural',4,'natural_20',false,
         'natural_1',false,'modifier',2,'total',6,'mode','disadvantage'
       ),'disadvantage'
     )
     OR NOT gm_s02.valid_d20_roll_result(
       jsonb_build_object(
         'dice',jsonb_build_array(4,17),'natural',17,'natural_20',false,
         'natural_1',false,'modifier',2,'total',19,'mode','advantage'
       ),'advantage'
     )
     OR NOT gm_s02.valid_d20_roll_result(
       jsonb_build_object(
         'dice',jsonb_build_array(4),'natural',4,'natural_20',false,
         'natural_1',false,'modifier',2,'total',6,'mode','normal'
       ),'normal'
     )
     OR gm_s02.valid_d20_roll_result(
       jsonb_build_object(
         'dice',jsonb_build_array(4,17),'natural',17,'natural_20',false,
         'natural_1',false,'modifier',2,'total',19,'mode','disadvantage'
       ),'disadvantage'
     )
     OR gm_s02.valid_d20_roll_result(
       jsonb_build_object(
         'dice',jsonb_build_array(4),'natural',4,'natural_20',false,
         'natural_1',false,'modifier',2,'total',6,'mode','disadvantage'
       ),'disadvantage'
     ) THEN
    RAISE EXCEPTION 'S02_D20_MODE_RECEIPT_VALIDATION_INVALID';
  END IF;

  -- End-to-end: a Wizard with only light-armor proficiency wears medium armor.
  -- S-02 must disadvantage the initiative roll, and the V5 receipt reader must
  -- accept the server-generated two-die disadvantage receipt.
  UPDATE public.dnd_players
     SET character=character||jsonb_build_object(
       'class','Wizard',
       'armorProficiencies',jsonb_build_array('light armor'),
       'classArmorProficiencies','[]'::jsonb,
       'inventoryState',jsonb_build_object(
         'version',1,
         'items',jsonb_build_array(jsonb_build_object(
           'instanceId','armor-rule-test-initiative-medium',
           'catalogId','phb:chest-armor',
           'name','Göğüs Zırhı','quantity',1,'equippedSlot','armor',
           'snapshot',jsonb_build_object(
             'id','phb:gogus-zirhi','name','Göğüs Zırhı','category','armor',
             'armorType','Orta','stealthDisadvantage',false
           )
         ))
       )
     )
   WHERE id=v_player_two AND room_id=v_room_id;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  SELECT v_room_id,r.turn_no-1,NULL,'gm',
         'Savaşa hazırlan. ' || '[[INISIYATIF_ISTEGI:' || v_player_two::text || ']]',
         'party'
    FROM public.dnd_rooms r
   WHERE r.id=v_room_id
   RETURNING id INTO v_message_id;

  PERFORM set_config('request.jwt.claim.sub',v_user_two::text,true);
  v_roll := public.s02_roll_gm_request(
    'GME2E01','fixture-invite-key-not-a-secret','dex','initiative',NULL
  );
  IF v_roll->'result'->>'armor_rule_disadvantage'<>'true'
     OR v_roll->'result'->>'mode'<>'disadvantage'
     OR jsonb_array_length(v_roll->'result'->'dice')<>2 THEN
    RAISE EXCEPTION 'S02_INITIATIVE_ARMOR_DISADVANTAGE_ROLL_INVALID: %',v_roll;
  END IF;

  v_dice:=v_roll->'result'->'dice';
  v_natural:=least((v_dice->>0)::integer,(v_dice->>1)::integer);
  IF (v_roll->'result'->>'natural')::integer<>v_natural THEN
    RAISE EXCEPTION 'S02_INITIATIVE_DISADVANTAGE_DID_NOT_KEEP_LOWER_DIE: %',v_roll;
  END IF;

  v_read:=public.s02_get_gm_initiative_receipts_v1(v_room_id);
  IF v_read->>'status'<>'ready'
     OR (v_read->>'expected_count')::integer<>1
     OR (v_read->>'received_count')::integer<>1
     OR jsonb_array_length(v_read->'results')<>1
     OR jsonb_array_length(v_read->'results'->0->'dice')<>2
     OR (v_read->'results'->0->>'natural')::integer<>v_natural THEN
    RAISE EXCEPTION 'S02_INITIATIVE_DISADVANTAGE_RECEIPT_READ_REJECTED: %',v_read;
  END IF;
END;
$armor_rolls$;

ROLLBACK;
