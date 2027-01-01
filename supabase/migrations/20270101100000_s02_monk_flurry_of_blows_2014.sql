-- D&D 5e 2014: server-authoritative Monk Flurry of Blows.
-- Two unarmed strikes are rolled in one S-02 receipt and applied in one Combat Owner
-- transaction. Ki and the bonus action are spent only when that receipt commits.
BEGIN;

CREATE TABLE IF NOT EXISTS gm_s02.monk_flurry_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id)
);
ALTER TABLE gm_s02.monk_flurry_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.monk_flurry_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.monk_flurry_receipts_2014 FROM PUBLIC,anon,authenticated,service_role;

-- Add attack-action counters to the existing private projection without broadening actor visibility.
DO $patch_turn_state$
DECLARE
  v_definition text;
  v_anchor text:=E'    ''action_used'',v_turn.action_used,\n';
  v_replacement text:=E'    ''action_used'',v_turn.action_used,\n'
    ||E'    ''attack_action_attacks_total'',v_turn.attack_action_attacks_total,\n'
    ||E'    ''attack_action_attacks_remaining'',v_turn.attack_action_attacks_remaining,\n';
BEGIN
  SELECT pg_get_functiondef(
    'public.s02_get_player_turn_state_v1(text,text)'::regprocedure
  ) INTO v_definition;
  IF position(v_anchor IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_TURN_STATE_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_anchor,v_replacement);
END;
$patch_turn_state$;

CREATE OR REPLACE FUNCTION public.s02_monk_flurry_v1(
  p_code text,
  p_invite text,
  p_request_id uuid,
  p_expected_encounter_revision bigint,
  p_expected_turn_revision bigint,
  p_target_one text,
  p_target_two text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_size integer;
  v_to_size integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_from_dx integer;
  v_from_dy integer;
  v_to_dx integer;
  v_to_dy integer;
  v_visible boolean;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_existing gm_s02.monk_flurry_receipts_2014%ROWTYPE;
  v_character jsonb;
  v_inventory jsonb;
  v_items jsonb;
  v_item jsonb;
  v_properties jsonb;
  v_ki_sheet jsonb;
  v_initial_ki integer;
  v_level integer;
  v_prof integer;
  v_str integer;
  v_dex integer;
  v_str_mod integer;
  v_ability_mod integer;
  v_ability text;
  v_die_sides integer;
  v_martial_arts boolean:=true;
  v_target_id text;
  v_target_ids text[]:=ARRAY[p_target_one,p_target_two];
  v_distance jsonb;
  v_cover jsonb;
  v_target_ac integer;
  v_mode text;
  v_advantage boolean;
  v_disadvantage boolean;
  v_dodge boolean;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_rolls jsonb;
  v_hit boolean;
  v_critical boolean;
  v_dice_count integer;
  v_damage_sum integer;
  v_damage_value integer;
  v_damage_roll integer;
  v_damage_dice jsonb;
  v_i integer;
  v_attack jsonb;
  v_attacks jsonb:='[]'::jsonb;
  v_total_damage integer:=0;
  v_hit_count integer:=0;
  v_request_digest text;
  v_action_id uuid;
  v_permit_id uuid;
  v_receipt_id uuid;
  v_message_id bigint;
  v_message_text text;
  v_output jsonb;
  v_result jsonb;
  v_now timestamptz:=clock_timestamp();
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_expected_encounter_revision IS NULL
     OR p_expected_encounter_revision<1 OR p_expected_turn_revision IS NULL
     OR p_expected_turn_revision<1
     OR nullif(btrim(coalesce(p_target_one,'')),'') IS NULL
     OR nullif(btrim(coalesce(p_target_two,'')),'') IS NULL
     OR length(p_target_one)>120 OR length(p_target_two)>120 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_INPUT_INVALID';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:monk-flurry:'||v_room.id::text||':'||p_request_id::text,0));

  v_request_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
    'feature','monk_flurry_of_blows_2014',
    'expected_encounter_revision',p_expected_encounter_revision,
    'expected_turn_revision',p_expected_turn_revision,
    'target_one',p_target_one,'target_two',p_target_two
  )::text,'UTF8')),'hex');

  SELECT * INTO v_existing
    FROM gm_s02.monk_flurry_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>v_request_digest THEN
      RETURN jsonb_build_object('status','conflict',
        'error_code','S02_MONK_FLURRY_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_existing.result||jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR UPDATE;
  IF NOT FOUND OR coalesce(v_encounter.initiative_state->>'status','')<>'active' THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_FLURRY_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;
  IF v_encounter.revision<>p_expected_encounter_revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_MONK_FLURRY_ENCOUNTER_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_FLURRY_APPROVED_SHEET_REQUIRED');
  END IF;

  IF translate(lower(btrim(coalesce(v_binding.approved_sheet->>'class',''))),
      'çğıöşü','cgiosu') NOT IN ('monk','kesis') THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_FLURRY_MONK_REQUIRED');
  END IF;
  IF coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_FLURRY_LEVEL_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 2 AND 20 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_FLURRY_LEVEL_TOO_LOW');
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   FOR UPDATE;
  IF NOT FOUND OR v_turn.actor_id<>v_member::text
     OR v_turn.turn_id IS NULL
     OR v_turn.revision<>p_expected_turn_revision
     OR coalesce(v_encounter.initiative_state->>'current_actor_id',
           v_encounter.initiative_state->'order'->v_turn.turn_index->>'actor_id')<>v_member::text THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_FLURRY_NOT_CURRENT_TURN');
  END IF;
  IF NOT v_turn.action_used
     OR v_turn.attack_action_attacks_remaining<>0
     OR cardinality(coalesce(v_turn.attack_action_weapon_instance_ids,ARRAY[]::text[]))<1 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_FLURRY_ATTACK_ACTION_NOT_COMPLETE');
  END IF;
  IF v_turn.bonus_action_used THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_FLURRY_BONUS_ACTION_ALREADY_SPENT');
  END IF;

  SELECT * INTO v_attacker
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR v_attacker.actor_type<>'player'
     OR v_attacker.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_MONK_FLURRY_CHARACTER_REVISION_CHANGED');
  END IF;
  IF v_attacker.hit_points<=0 OR v_attacker.movement_speed_ft<=0 OR EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_attacker.conditions,'[]'::jsonb)) c(value)
     WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
       IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
  ) THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_FLURRY_ACTOR_CANNOT_ACT');
  END IF;

  IF p_target_one=p_target_two AND p_target_one=v_member::text
     OR p_target_one=v_member::text OR p_target_two=v_member::text THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_FLURRY_SELF_TARGET_INVALID');
  END IF;

  v_str:=coalesce(nullif(v_binding.approved_sheet #>> '{abilityScores,str}','')::integer,10);
  v_dex:=coalesce(nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
  IF v_str NOT BETWEEN 1 AND 30 OR v_dex NOT BETWEEN 1 AND 30 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_FLURRY_ABILITY_SCORE_INVALID');
  END IF;
  v_prof:=2+floor((v_level-1)/4.0)::integer;
  v_str_mod:=floor((v_str-10)/2.0)::integer;

  v_inventory:=coalesce(v_binding.approved_sheet->'inventoryState','{}'::jsonb);
  v_items:=CASE WHEN jsonb_typeof(v_inventory->'items')='array'
    THEN v_inventory->'items' ELSE '[]'::jsonb END;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_items) item(value)
     WHERE coalesce(item.value->>'quantity','0') ~ '^[0-9]+$'
       AND (item.value->>'quantity')::integer>0
       AND item.value->>'equippedSlot' IN ('armor','shield')
  ) THEN
    v_martial_arts:=false;
  END IF;
  FOR v_item IN SELECT value FROM jsonb_array_elements(v_items)
  LOOP
    IF coalesce(v_item->>'quantity','0') !~ '^[0-9]+$'
       OR (v_item->>'quantity')::integer<1
       OR coalesce(v_item->>'equippedSlot','') NOT IN ('mainHand','offHand','rangedWeapon')
       OR coalesce(v_item #>> '{snapshot,category}',v_item->>'category','')<>'weapon' THEN
      CONTINUE;
    END IF;
    v_properties:=CASE
      WHEN jsonb_typeof(v_item #> '{snapshot,properties}')='array'
        THEN v_item #> '{snapshot,properties}'
      WHEN jsonb_typeof(v_item->'properties')='array' THEN v_item->'properties'
      ELSE '[]'::jsonb END;
    IF coalesce(v_item #>> '{snapshot,weaponKindCode}',v_item->>'weaponKindCode','')='R'
       OR v_properties ? 'A' OR v_properties ? 'H' OR v_properties ? '2H'
       OR NOT gm_s02.weapon_is_melee_one_handed(v_item)
       OR translate(lower(coalesce(v_item #>> '{snapshot,weaponCategory}',v_item->>'weaponCategory','')),
            'çğıöşü','cgiosu') NOT IN ('simple','basit')
       AND translate(lower(coalesce(v_item #>> '{snapshot,weaponSourceName}',v_item->>'name','')),
            'çğıöşü','cgiosu') NOT IN ('shortsword','kisa kilic') THEN
      v_martial_arts:=false;
    END IF;
  END LOOP;

  IF v_martial_arts THEN
    v_ability:='dex';
    v_ability_mod:=floor((v_dex-10)/2.0)::integer;
    v_die_sides:=CASE WHEN v_level>=17 THEN 10 WHEN v_level>=11 THEN 8
      WHEN v_level>=5 THEN 6 ELSE 4 END;
  ELSE
    v_ability:='str';
    v_ability_mod:=v_str_mod;
    v_die_sides:=0;
  END IF;

  -- Seed the resource ledger on first use from the approved character, then let
  -- the Combat Owner perform the actual atomic spend with the damage receipt.
  v_ki_sheet:=coalesce(v_binding.approved_sheet #> '{classResources,monk.ki}','{}'::jsonb);
  v_initial_ki:=v_level;
  IF coalesce(v_ki_sheet->>'current','') ~ '^[0-9]{1,2}$' THEN
    v_initial_ki:=(v_ki_sheet->>'current')::integer;
  END IF;
  IF v_initial_ki NOT BETWEEN 0 AND v_level THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_FLURRY_KI_SHEET_INVALID');
  END IF;
  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
  ) VALUES(v_room.id,v_member,'monk_ki',v_level,v_initial_ki,'short_or_long_rest',v_binding.revision)
  ON CONFLICT(room_id,member_id,feature_key) DO UPDATE
    SET maximum_uses=EXCLUDED.maximum_uses,
        uses_remaining=least(gm_s02.class_feature_resources.uses_remaining,EXCLUDED.maximum_uses),
        reset_kind='short_or_long_rest',source_revision=EXCLUDED.source_revision,
        updated_at=clock_timestamp()
  RETURNING * INTO v_resource;
  IF v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest' THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_MONK_FLURRY_KI_RESOURCE_INVALID');
  END IF;
  IF v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_FLURRY_NO_KI_REMAINING');
  END IF;

  SELECT * INTO v_scene FROM gm_scene.room_scenes
   WHERE room_id=v_room.id FOR SHARE;
  IF NOT FOUND OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_FLURRY_SCENE_REQUIRED');
  END IF;
  SELECT entity.value INTO v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF v_from_token IS NULL
     OR coalesce(v_from_token->>'x','') !~ '^[0-9]+    v_distance:=gm_s02.scene_grid_distance_internal_2014(
      v_room.id,v_encounter.encounter_id,v_member::text,v_target_id
    );
    IF v_distance->>'status'<>'ok'
       OR coalesce(v_distance->>'distance_feet','') !~ '^[0-9]+$'
       OR (v_distance->>'distance_feet')::integer>5 THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_FLURRY_TARGET_OUT_OF_REACH',
        'target_actor_id',v_target_id,'distance_status',v_distance->>'status',
        'distance_feet',v_distance->'distance_feet');
    END IF;
    SELECT * INTO v_target
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_target.hit_points<=0 THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_FLURRY_TARGET_INVALID','target_actor_id',v_target_id);
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('dead')
    ) THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_FLURRY_TARGET_INVALID','target_actor_id',v_target_id);
    END IF;

    v_cover:=gm_scene.cover_between_actors_2014(
      v_room.id,v_encounter.encounter_id,v_member::text,v_target_id
    );
    IF v_cover->>'cover_level'='total' THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_FLURRY_TARGET_TOTAL_COVER','target_actor_id',v_target_id);
    END IF;
    v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);

    v_advantage:=EXISTS(
      SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('prone','restrained','paralyzed','stunned','unconscious','blinded')
    );
    v_disadvantage:=EXISTS(
      SELECT 1 FROM jsonb_array_elements(coalesce(v_attacker.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('prone','blinded','restrained','poisoned')
    );
    v_dodge:=gm_scene.dodge_attack_disadvantage_2014(
      v_room.id,v_encounter.encounter_id,v_target_id,v_member::text
    );
    v_disadvantage:=v_disadvantage OR v_dodge;
    v_mode:=CASE WHEN v_advantage AND v_disadvantage THEN 'normal'
      WHEN v_advantage THEN 'advantage'
      WHEN v_disadvantage THEN 'disadvantage' ELSE 'normal' END;

    v_natural_a:=1+floor(random()*20)::integer;
    v_natural_b:=CASE WHEN v_mode='normal' THEN NULL ELSE 1+floor(random()*20)::integer END;
    v_natural:=CASE v_mode WHEN 'advantage' THEN greatest(v_natural_a,v_natural_b)
      WHEN 'disadvantage' THEN least(v_natural_a,v_natural_b) ELSE v_natural_a END;
    v_rolls:=CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END;
    -- A melee hit against a paralyzed or unconscious creature within 5 feet is critical.
    v_critical:=v_natural=20 OR EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('paralyzed','unconscious')
    );
    v_hit:=v_natural=20 OR (v_natural<>1 AND v_natural+v_ability_mod+v_prof>=v_target_ac);
    v_damage_dice:='[]'::jsonb;
    v_damage_sum:=0;
    IF v_hit AND v_martial_arts THEN
      v_dice_count:=CASE WHEN v_critical THEN 2 ELSE 1 END;
      FOR v_i IN 1..v_dice_count LOOP
        v_damage_roll:=1+floor(random()*v_die_sides)::integer;
        v_damage_dice:=v_damage_dice||jsonb_build_array(v_damage_roll);
        v_damage_sum:=v_damage_sum+v_damage_roll;
      END LOOP;
      v_damage_value:=greatest(0,v_damage_sum+v_ability_mod);
    ELSIF v_hit THEN
      v_damage_value:=greatest(0,1+v_str_mod);
    ELSE
      v_damage_value:=0;
    END IF;
    v_attack:=jsonb_build_object(
      'target_actor_id',v_target_id,
      'distance_feet',5,
      'attack_roll_mode',v_mode,
      'dice',v_rolls,
      'natural',v_natural,
      'attack_bonus',v_ability_mod+v_prof,
      'total',v_natural+v_ability_mod+v_prof,
      'ability',v_ability,
      'target_ac',v_target_ac,
      'cover_level',coalesce(v_cover->>'cover_level','none'),
      'hit',v_hit,
      'critical',v_critical,
      'damage_dice_formula',CASE WHEN v_martial_arts THEN '1d'||v_die_sides::text ELSE '1+STR' END,
      'damage_dice',v_damage_dice,
      'damage_dice_total',v_damage_sum,
      'damage_flat_bonus',CASE WHEN v_martial_arts THEN v_ability_mod ELSE 1+v_str_mod END,
      'damage_total',v_damage_value,
      'damage_type','bludgeoning',
      'damage_magical',v_level>=6,
      'martial_arts_applied',v_martial_arts
    );
    v_attacks:=v_attacks||jsonb_build_array(v_attack);
    v_total_damage:=v_total_damage+v_damage_value;
    IF v_hit THEN v_hit_count:=v_hit_count+1; END IF;
  END LOOP;

  v_action_id:=gen_random_uuid();
  v_permit_id:=gen_random_uuid();
  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision
  ) VALUES(
    v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,v_ability,NULL,'normal',
    v_now+interval '5 minutes',
    encode(sha256(convert_to(p_request_id::text||'|'||p_target_one||'|'||p_target_two||'|'||v_member::text,'UTF8')),'hex'),
    v_binding.revision
  );

  v_result:=jsonb_build_object(
    'roll_kind','weapon_attack','request_kind','attack',
    'dice',v_attacks->0->'dice',
    'natural',v_attacks->0->'natural',
    'ability',v_ability,
    'ability_modifier',v_ability_mod,
    'proficiency_bonus',v_prof,
    'modifier',v_ability_mod+v_prof,
    'total',v_attacks->0->'total',
    'target_actor_id',p_target_one,
    'target_ac',v_attacks->0->'target_ac',
    'hit',v_hit_count>0,
    'critical',coalesce((v_attacks->0->>'critical')::boolean,false),
    'weapon_name','Silahsız Saldırı',
    'weapon_instance_id','unarmed_strike',
    'damage_dice',v_attacks->0->'damage_dice',
    'damage_total',v_total_damage,
    'damage_type','bludgeoning',
    'damage_magical',v_level>=6,
    'damage_applied',false,
    'monk_flurry',true,
    'monk_flurry_attacks',v_attacks,
    'monk_flurry_die',CASE WHEN v_martial_arts THEN 'd'||v_die_sides::text ELSE '1+STR' END,
    'monk_martial_arts_active',v_martial_arts,
    'monk_level',v_level,
    'ki_remaining_before',v_resource.uses_remaining,
    'turn_id',v_turn.turn_id,
    'turn_revision',v_turn.revision,
    'encounter_id',v_encounter.encounter_id,
    'encounter_revision',v_encounter.revision,
    'sheet_revision',v_binding.revision,
    'bonus_action_attack',false,
    'two_weapon_attack_eligible',false,
    'weapon_loading',false,
    'attack_action_attacks_total',0,
    'ammunition_required',false,
    'sneak_attack_applied',false
  );

  v_message_text:='Darbe Yağmuru · '||
    '1) '||coalesce(v_attacks->0->>'target_actor_id','?')||
    ' · D20 ['||array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_attacks->0->'dice')),', ')||'] +'||
    coalesce(v_attacks->0->>'attack_bonus','0')||' = '||coalesce(v_attacks->0->>'total','?')||
    ' / AC '||coalesce(v_attacks->0->>'target_ac','?')||
    ' · '||CASE WHEN coalesce((v_attacks->0->>'hit')::boolean,false) THEN 'İSABET' ELSE 'ISKA' END||
    CASE WHEN coalesce((v_attacks->0->>'hit')::boolean,false)
      THEN ' · ['||array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_attacks->0->'damage_dice')),', ')||
        '] + '||coalesce(v_attacks->0->>'damage_flat_bonus','0')||
        ' = '||coalesce(v_attacks->0->>'damage_total','0')||' ezici' ELSE '' END||
    ' · 2) '||coalesce(v_attacks->1->>'target_actor_id','?')||
    ' · D20 ['||array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_attacks->1->'dice')),', ')||'] +'||
    coalesce(v_attacks->1->>'attack_bonus','0')||' = '||coalesce(v_attacks->1->>'total','?')||
    ' / AC '||coalesce(v_attacks->1->>'target_ac','?')||
    ' · '||CASE WHEN coalesce((v_attacks->1->>'hit')::boolean,false) THEN 'İSABET' ELSE 'ISKA' END||
    CASE WHEN coalesce((v_attacks->1->>'hit')::boolean,false)
      THEN ' · ['||array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_attacks->1->'damage_dice')),', ')||
        '] + '||coalesce(v_attacks->1->>'damage_flat_bonus','0')||
        ' = '||coalesce(v_attacks->1->>'damage_total','0')||' ezici' ELSE '' END||
    ' · Toplam hasar: '||v_total_damage||' ezici.';
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message_text,'party')
  RETURNING id INTO v_message_id;

  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES(
    v_receipt_id,v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,
    v_result,v_now+interval '1 year',v_now
  );

  v_output:=jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,'action_id',v_action_id,
    'permit_id',v_permit_id,'result',v_result,'request_kind','attack',
    'gm_message_id',v_message_id,'roll_message',v_message_text,
    'idempotent_replay',false
  );
  INSERT INTO gm_s02.roll_requests(
    room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result
  ) VALUES(
    v_room.id,v_member,v_message_id,'attack',0,v_permit_id,v_output
  );
  INSERT INTO gm_s02.monk_flurry_receipts_2014(
    room_id,member_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_request_id,v_request_digest,v_output);

  RETURN v_output;
END;
$function$;

ALTER FUNCTION public.s02_monk_flurry_v1(text,text,uuid,bigint,bigint,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_monk_flurry_v1(text,text,uuid,bigint,bigint,text,text)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_monk_flurry_v1(text,text,uuid,bigint,bigint,text,text)
  TO authenticated;

-- Flurry is a bonus-action feature after the Attack action, not another attack
-- within the Attack action. The normal Extra Attack receipt trigger must leave it
-- to the class-feature spend below.
DO $patch_attack_action_receipt_trigger$
DECLARE
  v_definition text;
  v_old text:=E'BEGIN\n  IF OLD.v5_combat_applied_at IS NOT NULL OR NEW.v5_combat_applied_at IS NULL THEN';
  v_new text:=E'BEGIN\n  IF coalesce(NEW.result->>''monk_flurry'',''false'')=''true'' THEN\n    RETURN NEW;\n  END IF;\n  IF OLD.v5_combat_applied_at IS NOT NULL OR NEW.v5_combat_applied_at IS NULL THEN';
BEGIN
  SELECT pg_get_functiondef(
    'gm_combat.consume_attack_action_before_receipt_apply_v1()'::regprocedure
  ) INTO v_definition;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_ATTACK_TRIGGER_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_attack_action_receipt_trigger$;

-- Extend the Combat Owner to apply both strike effects in a single transaction,
-- then spend one Ki and the bonus action before the receipt is marked applied.
DO $patch_monk_flurry_combat_owner$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_COMBAT_OWNER_REQUIRED';
  END IF;
  SELECT pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  ) INTO v_definition;

  v_old:=E'  v_sneak_attack_used boolean;\nBEGIN';
  v_new:=E'  v_sneak_attack_used boolean;\n'
    ||E'  v_monk_flurry boolean:=false;\n'
    ||E'  v_flurry_attack jsonb;\n'
    ||E'  v_flurry_target gm_combat.combatant_states%ROWTYPE;\n'
    ||E'  v_flurry_count integer:=0;\n'
    ||E'  v_flurry_total integer:=0;\n'
    ||E'  v_flurry_hits integer:=0;\n'
    ||E'  v_turn gm_combat.turn_economy%ROWTYPE;\n'
    ||E'  v_ki_resource gm_s02.class_feature_resources%ROWTYPE;\n'
    ||E'  v_monk_level integer;\n'
    ||E'  v_ki_remaining integer;\n'
    ||E'  v_new_ki_state jsonb;\nBEGIN';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_OWNER_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_attack:=v_receipt.result;\n  IF v_attack->>''roll_kind''<>''weapon_attack''';
  v_new:=E'  v_attack:=v_receipt.result;\n'
    ||E'  IF coalesce(v_attack->>''monk_flurry'',''false'') NOT IN (''true'',''false'') THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''V5_S02_MONK_FLURRY_FLAG_INVALID'');\n'
    ||E'  END IF;\n'
    ||E'  v_monk_flurry:=coalesce((v_attack->>''monk_flurry'')::boolean,false);\n'
    ||E'  IF v_attack->>''roll_kind''<>''weapon_attack''';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  -- Zero damage records a resolved miss without changing HP. A hit uses the\n'
    ||E'  -- already-rolled total; the Combat Owner still applies defenses and temp HP.\n'
    ||E'  v_effects:=jsonb_build_array(jsonb_build_object(\n'
    ||E'    ''type'',''damage'',\n'
    ||E'    ''target_actor_id'',v_target.actor_id,\n'
    ||E'    ''source_actor_id'',p_member_id::text,\n'
    ||E'    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,\n'
    ||E'    ''damage_type'',v_damage_type,\n'
    ||E'    ''magical'',v_magical,\n'
    ||E'    ''critical'',coalesce((v_attack->>''critical'')::boolean,false)\n'
    ||E'  ));';
  v_new:=E'  IF v_monk_flurry THEN\n'
    ||E'    IF jsonb_typeof(v_attack->''monk_flurry_attacks'') IS DISTINCT FROM ''array''\n'
    ||E'       OR jsonb_array_length(v_attack->''monk_flurry_attacks'')<>2\n'
    ||E'       OR coalesce(v_attack->>''monk_level'','''') !~ ''^[2-9][0-9]?$'' THEN\n'
    ||E'      RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''V5_S02_MONK_FLURRY_RECEIPT_INVALID'');\n'
    ||E'    END IF;\n'
    ||E'    v_monk_level:=(v_attack->>''monk_level'')::integer;\n'
    ||E'    IF v_monk_level NOT BETWEEN 2 AND 20\n'
    ||E'       OR coalesce(v_binding.approved_sheet->>''class'','''') NOT IN (''Monk'',''monk'',''Keşiş'',''Keşiş'')\n'
    ||E'       OR coalesce(v_binding.approved_sheet->>''level'','''') !~ ''^[1-9][0-9]?$''\n'
    ||E'       OR (v_binding.approved_sheet->>''level'')::integer<>v_monk_level\n'
    ||E'       OR coalesce((v_attack->>''damage_magical'')::boolean,false)<>(v_monk_level>=6) THEN\n'
    ||E'      RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''V5_S02_MONK_FLURRY_CLASS_OR_LEVEL_INVALID'');\n'
    ||E'    END IF;\n'
    ||E'    v_effects:=''[]''::jsonb;\n'
    ||E'    FOR v_flurry_attack IN SELECT value FROM jsonb_array_elements(v_attack->''monk_flurry_attacks'') LOOP\n'
    ||E'      IF jsonb_typeof(v_flurry_attack) IS DISTINCT FROM ''object''\n'
    ||E'         OR nullif(v_flurry_attack->>''target_actor_id'','''') IS NULL\n'
    ||E'         OR coalesce(v_flurry_attack->>''hit'','''') NOT IN (''true'',''false'')\n'
    ||E'         OR coalesce(v_flurry_attack->>''critical'','''') NOT IN (''true'',''false'')\n'
    ||E'         OR coalesce(v_flurry_attack->>''damage_total'','''') !~ ''^[0-9]{1,5}$''\n'
    ||E'         OR v_flurry_attack->>''damage_type''<>''bludgeoning''\n'
    ||E'         OR coalesce((v_flurry_attack->>''damage_magical'')::boolean,false)<>(v_monk_level>=6) THEN\n'
    ||E'        RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''V5_S02_MONK_FLURRY_STRIKE_INVALID'');\n'
    ||E'      END IF;\n'
    ||E'      SELECT * INTO v_flurry_target FROM gm_combat.combatant_states\n'
    ||E'       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n'
    ||E'         AND actor_id=v_flurry_attack->>''target_actor_id'' FOR UPDATE;\n'
    ||E'      IF NOT FOUND OR v_flurry_target.hit_points<=0\n'
    ||E'         OR v_flurry_attack->>''target_actor_id''=p_member_id::text THEN\n'
    ||E'        RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_S02_MONK_FLURRY_TARGET_CHANGED'');\n'
    ||E'      END IF;\n'
    ||E'      v_effects:=v_effects||jsonb_build_array(jsonb_build_object(\n'
    ||E'        ''type'',''damage'',''target_actor_id'',v_flurry_target.actor_id,\n'
    ||E'        ''source_actor_id'',p_member_id::text,\n'
    ||E'        ''amount'',CASE WHEN (v_flurry_attack->>''hit'')::boolean THEN (v_flurry_attack->>''damage_total'')::integer ELSE 0 END,\n'
    ||E'        ''damage_type'',''bludgeoning'',''magical'',v_monk_level>=6,\n'
    ||E'        ''critical'',(v_flurry_attack->>''critical'')::boolean\n'
    ||E'      ));\n'
    ||E'      v_flurry_count:=v_flurry_count+1;\n'
    ||E'      IF (v_flurry_attack->>''hit'')::boolean THEN\n'
    ||E'        v_flurry_hits:=v_flurry_hits+1;\n'
    ||E'        v_flurry_total:=v_flurry_total+(v_flurry_attack->>''damage_total'')::integer;\n'
    ||E'      END IF;\n'
    ||E'    END LOOP;\n'
    ||E'    IF v_flurry_count<>2 OR v_flurry_total<>(v_attack->>''damage_total'')::integer\n'
    ||E'       OR (v_flurry_hits>0) IS DISTINCT FROM (v_attack->>''hit'')::boolean THEN\n'
    ||E'      RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''V5_S02_MONK_FLURRY_TOTAL_MISMATCH'');\n'
    ||E'    END IF;\n'
    ||E'    v_hit:=v_flurry_hits>0;\n'
    ||E'    v_damage:=v_flurry_total;\n'
    ||E'    v_damage_type:=''bludgeoning'';\n'
    ||E'    v_magical:=v_monk_level>=6;\n'
    ||E'  ELSE\n'
    ||E'    -- Zero damage records a resolved miss without changing HP. A hit uses the\n'
    ||E'    -- already-rolled total; the Combat Owner still applies defenses and temp HP.\n'
    ||E'    v_effects:=jsonb_build_array(jsonb_build_object(\n'
    ||E'      ''type'',''damage'',''target_actor_id'',v_target.actor_id,\n'
    ||E'      ''source_actor_id'',p_member_id::text,\n'
    ||E'      ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,\n'
    ||E'      ''damage_type'',v_damage_type,''magical'',v_magical,\n'
    ||E'      ''critical'',coalesce((v_attack->>''critical'')::boolean,false)\n'
    ||E'    ));\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_OWNER_EFFECT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_ammunition_instance_id:=nullif(v_attack->>''ammunition_instance_id'','''');';
  v_new:=E'  IF v_monk_flurry THEN\n'
    ||E'    SELECT * INTO v_turn FROM gm_combat.turn_economy\n'
    ||E'     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text\n'
    ||E'     FOR UPDATE;\n'
    ||E'    IF NOT FOUND OR v_turn.actor_id<>p_member_id::text\n'
    ||E'       OR v_turn.turn_id::text IS DISTINCT FROM (v_attack->>''turn_id'')\n'
    ||E'       OR NOT v_turn.action_used OR v_turn.attack_action_attacks_remaining<>0\n'
    ||E'       OR v_turn.bonus_action_used THEN\n'
    ||E'      RAISE EXCEPTION ''V5_S02_MONK_FLURRY_BONUS_ACTION_OR_ATTACK_STATE_CHANGED'';\n'
    ||E'    END IF;\n'
    ||E'    SELECT * INTO v_ki_resource FROM gm_s02.class_feature_resources\n'
    ||E'     WHERE room_id=p_room_id AND member_id=p_member_id AND feature_key=''monk_ki''\n'
    ||E'     FOR UPDATE;\n'
    ||E'    IF NOT FOUND OR v_ki_resource.source_revision IS DISTINCT FROM v_binding.revision\n'
    ||E'       OR v_ki_resource.maximum_uses IS DISTINCT FROM v_monk_level\n'
    ||E'       OR v_ki_resource.reset_kind<>''short_or_long_rest''\n'
    ||E'       OR v_ki_resource.uses_remaining<1 THEN\n'
    ||E'      RAISE EXCEPTION ''V5_S02_MONK_FLURRY_KI_NO_LONGER_AVAILABLE'';\n'
    ||E'    END IF;\n'
    ||E'    v_ki_remaining:=v_ki_resource.uses_remaining-1;\n'
    ||E'    UPDATE gm_s02.class_feature_resources SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()\n'
    ||E'     WHERE room_id=p_room_id AND member_id=p_member_id AND feature_key=''monk_ki'';\n'
    ||E'    UPDATE gm_combat.turn_economy SET bonus_action_used=true,revision=revision+1,updated_at=clock_timestamp()\n'
    ||E'     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text\n'
    ||E'       AND bonus_action_used=false;\n'
    ||E'    IF NOT FOUND THEN RAISE EXCEPTION ''V5_S02_MONK_FLURRY_BONUS_ACTION_ATOMIC_SPEND_FAILED''; END IF;\n'
    ||E'    SELECT character INTO v_player_character FROM public.dnd_players\n'
    ||E'     WHERE id=p_member_id AND room_id=p_room_id AND role=''player'' FOR UPDATE;\n'
    ||E'    IF v_player_character IS NULL THEN RAISE EXCEPTION ''V5_S02_MONK_FLURRY_PLAYER_CHARACTER_MISSING''; END IF;\n'
    ||E'    v_new_ki_state:=jsonb_build_object(''max'',v_monk_level,''current'',v_ki_remaining,''recharge'',''short_or_long_rest'');\n'
    ||E'    v_player_character:=jsonb_set(v_player_character,''{classResources}'',\n'
    ||E'      coalesce(v_player_character->''classResources'',''{}''::jsonb)||jsonb_build_object(''monk.ki'',v_new_ki_state),true);\n'
    ||E'    UPDATE public.dnd_players SET character=v_player_character WHERE id=p_member_id AND room_id=p_room_id AND role=''player'';\n'
    ||E'    IF NOT FOUND THEN RAISE EXCEPTION ''V5_S02_MONK_FLURRY_PLAYER_SYNC_FAILED''; END IF;\n'
    ||E'    v_approved_sheet:=jsonb_set(v_binding.approved_sheet,''{classResources}'',\n'
    ||E'      coalesce(v_binding.approved_sheet->''classResources'',''{}''::jsonb)||jsonb_build_object(''monk.ki'',v_new_ki_state),true);\n'
    ||E'    UPDATE gm_s02.bindings SET approved_sheet=v_approved_sheet\n'
    ||E'     WHERE room_id=p_room_id AND member_id=p_member_id AND approved_revision=revision;\n'
    ||E'    IF NOT FOUND THEN RAISE EXCEPTION ''V5_S02_MONK_FLURRY_APPROVED_SHEET_SYNC_FAILED''; END IF;\n'
    ||E'    UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(\n'
    ||E'      coalesce(resource_snapshot,''{}''::jsonb),''{monk_ki}'',\n'
    ||E'      jsonb_build_object(''current'',v_ki_remaining,''maximum'',v_monk_level,\n'
    ||E'        ''recharge'',''short_or_long_rest'',''last_spent_turn_id'',v_turn.turn_id),true),\n'
    ||E'      state_revision=state_revision+1,updated_at=clock_timestamp()\n'
    ||E'     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text;\n'
    ||E'    IF NOT FOUND THEN RAISE EXCEPTION ''V5_S02_MONK_FLURRY_COMBATANT_RESOURCE_SYNC_FAILED''; END IF;\n'
    ||E'    v_result:=v_result||jsonb_build_object(''monk_flurry'',true,''ki_spent'',1,\n'
    ||E'      ''ki_remaining'',v_ki_remaining,''ki_maximum'',v_monk_level,\n'
    ||E'      ''bonus_action_used'',true,''feature_outcome'',''flurry_of_blows'');\n'
    ||E'  END IF;\n'
    ||E'  v_ammunition_instance_id:=nullif(v_attack->>''ammunition_instance_id'','''');';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_OWNER_SPEND_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_monk_flurry_combat_owner$;

COMMIT;

     OR coalesce(v_from_token->>'y','') !~ '^[0-9]+    v_distance:=gm_s02.scene_grid_distance_internal_2014(
      v_room.id,v_encounter.encounter_id,v_member::text,v_target_id
    );
    IF v_distance->>'status'<>'ok'
       OR coalesce(v_distance->>'distance_feet','') !~ '^[0-9]+$'
       OR (v_distance->>'distance_feet')::integer>5 THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_FLURRY_TARGET_OUT_OF_REACH',
        'target_actor_id',v_target_id,'distance_status',v_distance->>'status',
        'distance_feet',v_distance->'distance_feet');
    END IF;
    SELECT * INTO v_target
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_target.hit_points<=0 THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_FLURRY_TARGET_INVALID','target_actor_id',v_target_id);
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('dead')
    ) THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_FLURRY_TARGET_INVALID','target_actor_id',v_target_id);
    END IF;

    v_cover:=gm_scene.cover_between_actors_2014(
      v_room.id,v_encounter.encounter_id,v_member::text,v_target_id
    );
    IF v_cover->>'cover_level'='total' THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_FLURRY_TARGET_TOTAL_COVER','target_actor_id',v_target_id);
    END IF;
    v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);

    v_advantage:=EXISTS(
      SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('prone','restrained','paralyzed','stunned','unconscious','blinded')
    );
    v_disadvantage:=EXISTS(
      SELECT 1 FROM jsonb_array_elements(coalesce(v_attacker.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('prone','blinded','restrained','poisoned')
    );
    v_dodge:=gm_scene.dodge_attack_disadvantage_2014(
      v_room.id,v_encounter.encounter_id,v_target_id,v_member::text
    );
    v_disadvantage:=v_disadvantage OR v_dodge;
    v_mode:=CASE WHEN v_advantage AND v_disadvantage THEN 'normal'
      WHEN v_advantage THEN 'advantage'
      WHEN v_disadvantage THEN 'disadvantage' ELSE 'normal' END;

    v_natural_a:=1+floor(random()*20)::integer;
    v_natural_b:=CASE WHEN v_mode='normal' THEN NULL ELSE 1+floor(random()*20)::integer END;
    v_natural:=CASE v_mode WHEN 'advantage' THEN greatest(v_natural_a,v_natural_b)
      WHEN 'disadvantage' THEN least(v_natural_a,v_natural_b) ELSE v_natural_a END;
    v_rolls:=CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END;
    -- A melee hit against a paralyzed or unconscious creature within 5 feet is critical.
    v_critical:=v_natural=20 OR EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('paralyzed','unconscious')
    );
    v_hit:=v_natural=20 OR (v_natural<>1 AND v_natural+v_ability_mod+v_prof>=v_target_ac);
    v_damage_dice:='[]'::jsonb;
    v_damage_sum:=0;
    IF v_hit AND v_martial_arts THEN
      v_dice_count:=CASE WHEN v_critical THEN 2 ELSE 1 END;
      FOR v_i IN 1..v_dice_count LOOP
        v_damage_roll:=1+floor(random()*v_die_sides)::integer;
        v_damage_dice:=v_damage_dice||jsonb_build_array(v_damage_roll);
        v_damage_sum:=v_damage_sum+v_damage_roll;
      END LOOP;
      v_damage_value:=greatest(0,v_damage_sum+v_ability_mod);
    ELSIF v_hit THEN
      v_damage_value:=greatest(0,1+v_str_mod);
    ELSE
      v_damage_value:=0;
    END IF;
    v_attack:=jsonb_build_object(
      'target_actor_id',v_target_id,
      'distance_feet',5,
      'attack_roll_mode',v_mode,
      'dice',v_rolls,
      'natural',v_natural,
      'attack_bonus',v_ability_mod+v_prof,
      'total',v_natural+v_ability_mod+v_prof,
      'ability',v_ability,
      'target_ac',v_target_ac,
      'cover_level',coalesce(v_cover->>'cover_level','none'),
      'hit',v_hit,
      'critical',v_critical,
      'damage_dice_formula',CASE WHEN v_martial_arts THEN '1d'||v_die_sides::text ELSE '1+STR' END,
      'damage_dice',v_damage_dice,
      'damage_dice_total',v_damage_sum,
      'damage_flat_bonus',CASE WHEN v_martial_arts THEN v_ability_mod ELSE 1+v_str_mod END,
      'damage_total',v_damage_value,
      'damage_type','bludgeoning',
      'damage_magical',v_level>=6,
      'martial_arts_applied',v_martial_arts
    );
    v_attacks:=v_attacks||jsonb_build_array(v_attack);
    v_total_damage:=v_total_damage+v_damage_value;
    IF v_hit THEN v_hit_count:=v_hit_count+1; END IF;
  END LOOP;

  v_action_id:=gen_random_uuid();
  v_permit_id:=gen_random_uuid();
  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision
  ) VALUES(
    v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,v_ability,NULL,'normal',
    v_now+interval '5 minutes',
    encode(sha256(convert_to(p_request_id::text||'|'||p_target_one||'|'||p_target_two||'|'||v_member::text,'UTF8')),'hex'),
    v_binding.revision
  );

  v_result:=jsonb_build_object(
    'roll_kind','weapon_attack','request_kind','attack',
    'dice',v_attacks->0->'dice',
    'natural',v_attacks->0->'natural',
    'ability',v_ability,
    'ability_modifier',v_ability_mod,
    'proficiency_bonus',v_prof,
    'modifier',v_ability_mod+v_prof,
    'total',v_attacks->0->'total',
    'target_actor_id',p_target_one,
    'target_ac',v_attacks->0->'target_ac',
    'hit',v_hit_count>0,
    'critical',coalesce((v_attacks->0->>'critical')::boolean,false),
    'weapon_name','Silahsız Saldırı',
    'weapon_instance_id','unarmed_strike',
    'damage_dice',v_attacks->0->'damage_dice',
    'damage_total',v_total_damage,
    'damage_type','bludgeoning',
    'damage_magical',v_level>=6,
    'damage_applied',false,
    'monk_flurry',true,
    'monk_flurry_attacks',v_attacks,
    'monk_flurry_die',CASE WHEN v_martial_arts THEN 'd'||v_die_sides::text ELSE '1+STR' END,
    'monk_martial_arts_active',v_martial_arts,
    'monk_level',v_level,
    'ki_remaining_before',v_resource.uses_remaining,
    'turn_id',v_turn.turn_id,
    'turn_revision',v_turn.revision,
    'encounter_id',v_encounter.encounter_id,
    'encounter_revision',v_encounter.revision,
    'sheet_revision',v_binding.revision,
    'bonus_action_attack',false,
    'two_weapon_attack_eligible',false,
    'weapon_loading',false,
    'attack_action_attacks_total',0,
    'ammunition_required',false,
    'sneak_attack_applied',false
  );

  v_message_text:='Darbe Yağmuru · 2 silahsız saldırı: '||
    coalesce(v_attacks->0->>'target_actor_id','?')||' '||
    CASE WHEN coalesce((v_attacks->0->>'hit')::boolean,false) THEN 'İSABET' ELSE 'ISKA' END||
    ' · '||coalesce(v_attacks->1->>'target_actor_id','?')||' '||
    CASE WHEN coalesce((v_attacks->1->>'hit')::boolean,false) THEN 'İSABET' ELSE 'ISKA' END||
    ' · Toplam hasar: '||v_total_damage||' ezici.';
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message_text,'party')
  RETURNING id INTO v_message_id;

  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES(
    v_receipt_id,v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,
    v_result,v_now+interval '1 year',v_now
  );

  v_output:=jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,'action_id',v_action_id,
    'permit_id',v_permit_id,'result',v_result,'request_kind','attack',
    'gm_message_id',v_message_id,'roll_message',v_message_text,
    'idempotent_replay',false
  );
  INSERT INTO gm_s02.roll_requests(
    room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result
  ) VALUES(
    v_room.id,v_member,v_message_id,'attack',0,v_permit_id,v_output
  );
  INSERT INTO gm_s02.monk_flurry_receipts_2014(
    room_id,member_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_request_id,v_request_digest,v_output);

  RETURN v_output;
END;
$function$;

ALTER FUNCTION public.s02_monk_flurry_v1(text,text,uuid,bigint,bigint,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_monk_flurry_v1(text,text,uuid,bigint,bigint,text,text)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_monk_flurry_v1(text,text,uuid,bigint,bigint,text,text)
  TO authenticated;

-- Flurry is a bonus-action feature after the Attack action, not another attack
-- within the Attack action. The normal Extra Attack receipt trigger must leave it
-- to the class-feature spend below.
DO $patch_attack_action_receipt_trigger$
DECLARE
  v_definition text;
  v_old text:=E'BEGIN\n  IF OLD.v5_combat_applied_at IS NOT NULL OR NEW.v5_combat_applied_at IS NULL THEN';
  v_new text:=E'BEGIN\n  IF coalesce(NEW.result->>''monk_flurry'',''false'')=''true'' THEN\n    RETURN NEW;\n  END IF;\n  IF OLD.v5_combat_applied_at IS NOT NULL OR NEW.v5_combat_applied_at IS NULL THEN';
BEGIN
  SELECT pg_get_functiondef(
    'gm_combat.consume_attack_action_before_receipt_apply_v1()'::regprocedure
  ) INTO v_definition;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_ATTACK_TRIGGER_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_attack_action_receipt_trigger$;

-- Extend the Combat Owner to apply both strike effects in a single transaction,
-- then spend one Ki and the bonus action before the receipt is marked applied.
DO $patch_monk_flurry_combat_owner$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_COMBAT_OWNER_REQUIRED';
  END IF;
  SELECT pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  ) INTO v_definition;

  v_old:=E'  v_sneak_attack_used boolean;\nBEGIN';
  v_new:=E'  v_sneak_attack_used boolean;\n'
    ||E'  v_monk_flurry boolean:=false;\n'
    ||E'  v_flurry_attack jsonb;\n'
    ||E'  v_flurry_target gm_combat.combatant_states%ROWTYPE;\n'
    ||E'  v_flurry_count integer:=0;\n'
    ||E'  v_flurry_total integer:=0;\n'
    ||E'  v_flurry_hits integer:=0;\n'
    ||E'  v_turn gm_combat.turn_economy%ROWTYPE;\n'
    ||E'  v_ki_resource gm_s02.class_feature_resources%ROWTYPE;\n'
    ||E'  v_monk_level integer;\n'
    ||E'  v_ki_remaining integer;\n'
    ||E'  v_new_ki_state jsonb;\nBEGIN';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_OWNER_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_attack:=v_receipt.result;\n  IF v_attack->>''roll_kind''<>''weapon_attack''';
  v_new:=E'  v_attack:=v_receipt.result;\n'
    ||E'  IF coalesce(v_attack->>''monk_flurry'',''false'') NOT IN (''true'',''false'') THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''V5_S02_MONK_FLURRY_FLAG_INVALID'');\n'
    ||E'  END IF;\n'
    ||E'  v_monk_flurry:=coalesce((v_attack->>''monk_flurry'')::boolean,false);\n'
    ||E'  IF v_attack->>''roll_kind''<>''weapon_attack''';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  -- Zero damage records a resolved miss without changing HP. A hit uses the\n'
    ||E'  -- already-rolled total; the Combat Owner still applies defenses and temp HP.\n'
    ||E'  v_effects:=jsonb_build_array(jsonb_build_object(\n'
    ||E'    ''type'',''damage'',\n'
    ||E'    ''target_actor_id'',v_target.actor_id,\n'
    ||E'    ''source_actor_id'',p_member_id::text,\n'
    ||E'    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,\n'
    ||E'    ''damage_type'',v_damage_type,\n'
    ||E'    ''magical'',v_magical,\n'
    ||E'    ''critical'',coalesce((v_attack->>''critical'')::boolean,false)\n'
    ||E'  ));';
  v_new:=E'  IF v_monk_flurry THEN\n'
    ||E'    IF jsonb_typeof(v_attack->''monk_flurry_attacks'') IS DISTINCT FROM ''array''\n'
    ||E'       OR jsonb_array_length(v_attack->''monk_flurry_attacks'')<>2\n'
    ||E'       OR coalesce(v_attack->>''monk_level'','''') !~ ''^[2-9][0-9]?$'' THEN\n'
    ||E'      RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''V5_S02_MONK_FLURRY_RECEIPT_INVALID'');\n'
    ||E'    END IF;\n'
    ||E'    v_monk_level:=(v_attack->>''monk_level'')::integer;\n'
    ||E'    IF v_monk_level NOT BETWEEN 2 AND 20\n'
    ||E'       OR coalesce(v_binding.approved_sheet->>''class'','''') NOT IN (''Monk'',''monk'',''Keşiş'',''Keşiş'')\n'
    ||E'       OR coalesce(v_binding.approved_sheet->>''level'','''') !~ ''^[1-9][0-9]?$''\n'
    ||E'       OR (v_binding.approved_sheet->>''level'')::integer<>v_monk_level\n'
    ||E'       OR coalesce((v_attack->>''damage_magical'')::boolean,false)<>(v_monk_level>=6) THEN\n'
    ||E'      RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''V5_S02_MONK_FLURRY_CLASS_OR_LEVEL_INVALID'');\n'
    ||E'    END IF;\n'
    ||E'    v_effects:=''[]''::jsonb;\n'
    ||E'    FOR v_flurry_attack IN SELECT value FROM jsonb_array_elements(v_attack->''monk_flurry_attacks'') LOOP\n'
    ||E'      IF jsonb_typeof(v_flurry_attack) IS DISTINCT FROM ''object''\n'
    ||E'         OR nullif(v_flurry_attack->>''target_actor_id'','''') IS NULL\n'
    ||E'         OR coalesce(v_flurry_attack->>''hit'','''') NOT IN (''true'',''false'')\n'
    ||E'         OR coalesce(v_flurry_attack->>''critical'','''') NOT IN (''true'',''false'')\n'
    ||E'         OR coalesce(v_flurry_attack->>''damage_total'','''') !~ ''^[0-9]{1,5}$''\n'
    ||E'         OR v_flurry_attack->>''damage_type''<>''bludgeoning''\n'
    ||E'         OR coalesce((v_flurry_attack->>''damage_magical'')::boolean,false)<>(v_monk_level>=6) THEN\n'
    ||E'        RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''V5_S02_MONK_FLURRY_STRIKE_INVALID'');\n'
    ||E'      END IF;\n'
    ||E'      SELECT * INTO v_flurry_target FROM gm_combat.combatant_states\n'
    ||E'       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n'
    ||E'         AND actor_id=v_flurry_attack->>''target_actor_id'' FOR UPDATE;\n'
    ||E'      IF NOT FOUND OR v_flurry_target.hit_points<=0\n'
    ||E'         OR v_flurry_attack->>''target_actor_id''=p_member_id::text THEN\n'
    ||E'        RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_S02_MONK_FLURRY_TARGET_CHANGED'');\n'
    ||E'      END IF;\n'
    ||E'      v_effects:=v_effects||jsonb_build_array(jsonb_build_object(\n'
    ||E'        ''type'',''damage'',''target_actor_id'',v_flurry_target.actor_id,\n'
    ||E'        ''source_actor_id'',p_member_id::text,\n'
    ||E'        ''amount'',CASE WHEN (v_flurry_attack->>''hit'')::boolean THEN (v_flurry_attack->>''damage_total'')::integer ELSE 0 END,\n'
    ||E'        ''damage_type'',''bludgeoning'',''magical'',v_monk_level>=6,\n'
    ||E'        ''critical'',(v_flurry_attack->>''critical'')::boolean\n'
    ||E'      ));\n'
    ||E'      v_flurry_count:=v_flurry_count+1;\n'
    ||E'      IF (v_flurry_attack->>''hit'')::boolean THEN\n'
    ||E'        v_flurry_hits:=v_flurry_hits+1;\n'
    ||E'        v_flurry_total:=v_flurry_total+(v_flurry_attack->>''damage_total'')::integer;\n'
    ||E'      END IF;\n'
    ||E'    END LOOP;\n'
    ||E'    IF v_flurry_count<>2 OR v_flurry_total<>(v_attack->>''damage_total'')::integer\n'
    ||E'       OR (v_flurry_hits>0) IS DISTINCT FROM (v_attack->>''hit'')::boolean THEN\n'
    ||E'      RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''V5_S02_MONK_FLURRY_TOTAL_MISMATCH'');\n'
    ||E'    END IF;\n'
    ||E'    v_hit:=v_flurry_hits>0;\n'
    ||E'    v_damage:=v_flurry_total;\n'
    ||E'    v_damage_type:=''bludgeoning'';\n'
    ||E'    v_magical:=v_monk_level>=6;\n'
    ||E'  ELSE\n'
    ||E'    -- Zero damage records a resolved miss without changing HP. A hit uses the\n'
    ||E'    -- already-rolled total; the Combat Owner still applies defenses and temp HP.\n'
    ||E'    v_effects:=jsonb_build_array(jsonb_build_object(\n'
    ||E'      ''type'',''damage'',''target_actor_id'',v_target.actor_id,\n'
    ||E'      ''source_actor_id'',p_member_id::text,\n'
    ||E'      ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,\n'
    ||E'      ''damage_type'',v_damage_type,''magical'',v_magical,\n'
    ||E'      ''critical'',coalesce((v_attack->>''critical'')::boolean,false)\n'
    ||E'    ));\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_OWNER_EFFECT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_ammunition_instance_id:=nullif(v_attack->>''ammunition_instance_id'','''');';
  v_new:=E'  IF v_monk_flurry THEN\n'
    ||E'    SELECT * INTO v_turn FROM gm_combat.turn_economy\n'
    ||E'     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text\n'
    ||E'     FOR UPDATE;\n'
    ||E'    IF NOT FOUND OR v_turn.actor_id<>p_member_id::text\n'
    ||E'       OR v_turn.turn_id::text IS DISTINCT FROM (v_attack->>''turn_id'')\n'
    ||E'       OR NOT v_turn.action_used OR v_turn.attack_action_attacks_remaining<>0\n'
    ||E'       OR v_turn.bonus_action_used THEN\n'
    ||E'      RAISE EXCEPTION ''V5_S02_MONK_FLURRY_BONUS_ACTION_OR_ATTACK_STATE_CHANGED'';\n'
    ||E'    END IF;\n'
    ||E'    SELECT * INTO v_ki_resource FROM gm_s02.class_feature_resources\n'
    ||E'     WHERE room_id=p_room_id AND member_id=p_member_id AND feature_key=''monk_ki''\n'
    ||E'     FOR UPDATE;\n'
    ||E'    IF NOT FOUND OR v_ki_resource.source_revision IS DISTINCT FROM v_binding.revision\n'
    ||E'       OR v_ki_resource.maximum_uses IS DISTINCT FROM v_monk_level\n'
    ||E'       OR v_ki_resource.reset_kind<>''short_or_long_rest''\n'
    ||E'       OR v_ki_resource.uses_remaining<1 THEN\n'
    ||E'      RAISE EXCEPTION ''V5_S02_MONK_FLURRY_KI_NO_LONGER_AVAILABLE'';\n'
    ||E'    END IF;\n'
    ||E'    v_ki_remaining:=v_ki_resource.uses_remaining-1;\n'
    ||E'    UPDATE gm_s02.class_feature_resources SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()\n'
    ||E'     WHERE room_id=p_room_id AND member_id=p_member_id AND feature_key=''monk_ki'';\n'
    ||E'    UPDATE gm_combat.turn_economy SET bonus_action_used=true,revision=revision+1,updated_at=clock_timestamp()\n'
    ||E'     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text\n'
    ||E'       AND bonus_action_used=false;\n'
    ||E'    IF NOT FOUND THEN RAISE EXCEPTION ''V5_S02_MONK_FLURRY_BONUS_ACTION_ATOMIC_SPEND_FAILED''; END IF;\n'
    ||E'    SELECT character INTO v_player_character FROM public.dnd_players\n'
    ||E'     WHERE id=p_member_id AND room_id=p_room_id AND role=''player'' FOR UPDATE;\n'
    ||E'    IF v_player_character IS NULL THEN RAISE EXCEPTION ''V5_S02_MONK_FLURRY_PLAYER_CHARACTER_MISSING''; END IF;\n'
    ||E'    v_new_ki_state:=jsonb_build_object(''max'',v_monk_level,''current'',v_ki_remaining,''recharge'',''short_or_long_rest'');\n'
    ||E'    v_player_character:=jsonb_set(v_player_character,''{classResources}'',\n'
    ||E'      coalesce(v_player_character->''classResources'',''{}''::jsonb)||jsonb_build_object(''monk.ki'',v_new_ki_state),true);\n'
    ||E'    UPDATE public.dnd_players SET character=v_player_character WHERE id=p_member_id AND room_id=p_room_id AND role=''player'';\n'
    ||E'    IF NOT FOUND THEN RAISE EXCEPTION ''V5_S02_MONK_FLURRY_PLAYER_SYNC_FAILED''; END IF;\n'
    ||E'    v_approved_sheet:=jsonb_set(v_binding.approved_sheet,''{classResources}'',\n'
    ||E'      coalesce(v_binding.approved_sheet->''classResources'',''{}''::jsonb)||jsonb_build_object(''monk.ki'',v_new_ki_state),true);\n'
    ||E'    UPDATE gm_s02.bindings SET approved_sheet=v_approved_sheet\n'
    ||E'     WHERE room_id=p_room_id AND member_id=p_member_id AND approved_revision=revision;\n'
    ||E'    IF NOT FOUND THEN RAISE EXCEPTION ''V5_S02_MONK_FLURRY_APPROVED_SHEET_SYNC_FAILED''; END IF;\n'
    ||E'    UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(\n'
    ||E'      coalesce(resource_snapshot,''{}''::jsonb),''{monk_ki}'',\n'
    ||E'      jsonb_build_object(''current'',v_ki_remaining,''maximum'',v_monk_level,\n'
    ||E'        ''recharge'',''short_or_long_rest'',''last_spent_turn_id'',v_turn.turn_id),true),\n'
    ||E'      state_revision=state_revision+1,updated_at=clock_timestamp()\n'
    ||E'     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text;\n'
    ||E'    IF NOT FOUND THEN RAISE EXCEPTION ''V5_S02_MONK_FLURRY_COMBATANT_RESOURCE_SYNC_FAILED''; END IF;\n'
    ||E'    v_result:=v_result||jsonb_build_object(''monk_flurry'',true,''ki_spent'',1,\n'
    ||E'      ''ki_remaining'',v_ki_remaining,''ki_maximum'',v_monk_level,\n'
    ||E'      ''bonus_action_used'',true,''feature_outcome'',''flurry_of_blows'');\n'
    ||E'  END IF;\n'
    ||E'  v_ammunition_instance_id:=nullif(v_attack->>''ammunition_instance_id'','''');';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_OWNER_SPEND_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_monk_flurry_combat_owner$;

COMMIT;
 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_FLURRY_ATTACKER_TOKEN_INVALID');
  END IF;
  v_from_x:=(v_from_token->>'x')::integer;
  v_from_y:=(v_from_token->>'y')::integer;
  v_from_size:=gm_s02.scene_grid_footprint_cells_2014(v_attacker.actor_type,v_attacker.sheet_snapshot);
  IF v_from_size IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_FLURRY_ATTACKER_SIZE_UNKNOWN');
  END IF;

  FOREACH v_target_id IN ARRAY v_target_ids LOOP
    v_distance:=gm_s02.scene_grid_distance_internal_2014(
      v_room.id,v_encounter.encounter_id,v_member::text,v_target_id
    );
    IF v_distance->>'status'<>'ok'
       OR coalesce(v_distance->>'distance_feet','') !~ '^[0-9]+$'
       OR (v_distance->>'distance_feet')::integer>5 THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_FLURRY_TARGET_OUT_OF_REACH',
        'target_actor_id',v_target_id,'distance_status',v_distance->>'status',
        'distance_feet',v_distance->'distance_feet');
    END IF;
    SELECT * INTO v_target
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_target_id
     FOR UPDATE;
    IF NOT FOUND OR v_target.hit_points<=0 THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_FLURRY_TARGET_INVALID','target_actor_id',v_target_id);
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('dead')
    ) THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_FLURRY_TARGET_INVALID','target_actor_id',v_target_id);
    END IF;

    SELECT entity.value INTO v_to_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_target_id;
    IF v_to_token IS NULL
       OR coalesce(v_to_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_to_token->>'y','') !~ '^[0-9]+$' THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_FLURRY_TARGET_TOKEN_INVALID','target_actor_id',v_target_id);
    END IF;
    v_to_x:=(v_to_token->>'x')::integer;
    v_to_y:=(v_to_token->>'y')::integer;
    v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
    IF v_to_size IS NULL THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_FLURRY_TARGET_SIZE_UNKNOWN','target_actor_id',v_target_id);
    END IF;
    v_visible:=false;
    FOR v_from_dx IN 0..v_from_size-1 LOOP
      FOR v_from_dy IN 0..v_from_size-1 LOOP
        FOR v_to_dx IN 0..v_to_size-1 LOOP
          FOR v_to_dy IN 0..v_to_size-1 LOOP
            IF gm_scene.line_of_sight_clear_2014(
              v_scene.scene_json,v_from_x+v_from_dx,v_from_y+v_from_dy,
              v_to_x+v_to_dx,v_to_y+v_to_dy
            ) THEN
              v_visible:=true;
              EXIT;
            END IF;
          END LOOP;
          EXIT WHEN v_visible;
        END LOOP;
        EXIT WHEN v_visible;
      END LOOP;
      EXIT WHEN v_visible;
    END LOOP;
    IF NOT v_visible THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_FLURRY_TARGET_NOT_VISIBLE','target_actor_id',v_target_id);
    END IF;

    v_cover:=gm_scene.cover_between_actors_2014(
      v_room.id,v_encounter.encounter_id,v_member::text,v_target_id
    );
    IF v_cover->>'cover_level'='total' THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_FLURRY_TARGET_TOTAL_COVER','target_actor_id',v_target_id);
    END IF;
    v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);

    v_advantage:=EXISTS(
      SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('prone','restrained','paralyzed','stunned','unconscious','blinded')
    );
    v_disadvantage:=EXISTS(
      SELECT 1 FROM jsonb_array_elements(coalesce(v_attacker.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('prone','blinded','restrained','poisoned')
    );
    v_dodge:=gm_scene.dodge_attack_disadvantage_2014(
      v_room.id,v_encounter.encounter_id,v_target_id,v_member::text
    );
    v_disadvantage:=v_disadvantage OR v_dodge;
    v_mode:=CASE WHEN v_advantage AND v_disadvantage THEN 'normal'
      WHEN v_advantage THEN 'advantage'
      WHEN v_disadvantage THEN 'disadvantage' ELSE 'normal' END;

    v_natural_a:=1+floor(random()*20)::integer;
    v_natural_b:=CASE WHEN v_mode='normal' THEN NULL ELSE 1+floor(random()*20)::integer END;
    v_natural:=CASE v_mode WHEN 'advantage' THEN greatest(v_natural_a,v_natural_b)
      WHEN 'disadvantage' THEN least(v_natural_a,v_natural_b) ELSE v_natural_a END;
    v_rolls:=CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END;
    -- A melee hit against a paralyzed or unconscious creature within 5 feet is critical.
    v_critical:=v_natural=20 OR EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('paralyzed','unconscious')
    );
    v_hit:=v_natural=20 OR (v_natural<>1 AND v_natural+v_ability_mod+v_prof>=v_target_ac);
    v_damage_dice:='[]'::jsonb;
    v_damage_sum:=0;
    IF v_hit AND v_martial_arts THEN
      v_dice_count:=CASE WHEN v_critical THEN 2 ELSE 1 END;
      FOR v_i IN 1..v_dice_count LOOP
        v_damage_roll:=1+floor(random()*v_die_sides)::integer;
        v_damage_dice:=v_damage_dice||jsonb_build_array(v_damage_roll);
        v_damage_sum:=v_damage_sum+v_damage_roll;
      END LOOP;
      v_damage_value:=greatest(0,v_damage_sum+v_ability_mod);
    ELSIF v_hit THEN
      v_damage_value:=greatest(0,1+v_str_mod);
    ELSE
      v_damage_value:=0;
    END IF;
    v_attack:=jsonb_build_object(
      'target_actor_id',v_target_id,
      'distance_feet',5,
      'attack_roll_mode',v_mode,
      'dice',v_rolls,
      'natural',v_natural,
      'attack_bonus',v_ability_mod+v_prof,
      'total',v_natural+v_ability_mod+v_prof,
      'ability',v_ability,
      'target_ac',v_target_ac,
      'cover_level',coalesce(v_cover->>'cover_level','none'),
      'hit',v_hit,
      'critical',v_critical,
      'damage_dice_formula',CASE WHEN v_martial_arts THEN '1d'||v_die_sides::text ELSE '1+STR' END,
      'damage_dice',v_damage_dice,
      'damage_dice_total',v_damage_sum,
      'damage_flat_bonus',CASE WHEN v_martial_arts THEN v_ability_mod ELSE 1+v_str_mod END,
      'damage_total',v_damage_value,
      'damage_type','bludgeoning',
      'damage_magical',v_level>=6,
      'martial_arts_applied',v_martial_arts
    );
    v_attacks:=v_attacks||jsonb_build_array(v_attack);
    v_total_damage:=v_total_damage+v_damage_value;
    IF v_hit THEN v_hit_count:=v_hit_count+1; END IF;
  END LOOP;

  v_action_id:=gen_random_uuid();
  v_permit_id:=gen_random_uuid();
  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision
  ) VALUES(
    v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,v_ability,NULL,'normal',
    v_now+interval '5 minutes',
    encode(sha256(convert_to(p_request_id::text||'|'||p_target_one||'|'||p_target_two||'|'||v_member::text,'UTF8')),'hex'),
    v_binding.revision
  );

  v_result:=jsonb_build_object(
    'roll_kind','weapon_attack','request_kind','attack',
    'dice',v_attacks->0->'dice',
    'natural',v_attacks->0->'natural',
    'ability',v_ability,
    'ability_modifier',v_ability_mod,
    'proficiency_bonus',v_prof,
    'modifier',v_ability_mod+v_prof,
    'total',v_attacks->0->'total',
    'target_actor_id',p_target_one,
    'target_ac',v_attacks->0->'target_ac',
    'hit',v_hit_count>0,
    'critical',coalesce((v_attacks->0->>'critical')::boolean,false),
    'weapon_name','Silahsız Saldırı',
    'weapon_instance_id','unarmed_strike',
    'damage_dice',v_attacks->0->'damage_dice',
    'damage_total',v_total_damage,
    'damage_type','bludgeoning',
    'damage_magical',v_level>=6,
    'damage_applied',false,
    'monk_flurry',true,
    'monk_flurry_attacks',v_attacks,
    'monk_flurry_die',CASE WHEN v_martial_arts THEN 'd'||v_die_sides::text ELSE '1+STR' END,
    'monk_martial_arts_active',v_martial_arts,
    'monk_level',v_level,
    'ki_remaining_before',v_resource.uses_remaining,
    'turn_id',v_turn.turn_id,
    'turn_revision',v_turn.revision,
    'encounter_id',v_encounter.encounter_id,
    'encounter_revision',v_encounter.revision,
    'sheet_revision',v_binding.revision,
    'bonus_action_attack',false,
    'two_weapon_attack_eligible',false,
    'weapon_loading',false,
    'attack_action_attacks_total',0,
    'ammunition_required',false,
    'sneak_attack_applied',false
  );

  v_message_text:='Darbe Yağmuru · 2 silahsız saldırı: '||
    coalesce(v_attacks->0->>'target_actor_id','?')||' '||
    CASE WHEN coalesce((v_attacks->0->>'hit')::boolean,false) THEN 'İSABET' ELSE 'ISKA' END||
    ' · '||coalesce(v_attacks->1->>'target_actor_id','?')||' '||
    CASE WHEN coalesce((v_attacks->1->>'hit')::boolean,false) THEN 'İSABET' ELSE 'ISKA' END||
    ' · Toplam hasar: '||v_total_damage||' ezici.';
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message_text,'party')
  RETURNING id INTO v_message_id;

  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES(
    v_receipt_id,v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,
    v_result,v_now+interval '1 year',v_now
  );

  v_output:=jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,'action_id',v_action_id,
    'permit_id',v_permit_id,'result',v_result,'request_kind','attack',
    'gm_message_id',v_message_id,'roll_message',v_message_text,
    'idempotent_replay',false
  );
  INSERT INTO gm_s02.roll_requests(
    room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result
  ) VALUES(
    v_room.id,v_member,v_message_id,'attack',0,v_permit_id,v_output
  );
  INSERT INTO gm_s02.monk_flurry_receipts_2014(
    room_id,member_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_request_id,v_request_digest,v_output);

  RETURN v_output;
END;
$function$;

ALTER FUNCTION public.s02_monk_flurry_v1(text,text,uuid,bigint,bigint,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_monk_flurry_v1(text,text,uuid,bigint,bigint,text,text)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_monk_flurry_v1(text,text,uuid,bigint,bigint,text,text)
  TO authenticated;

-- Flurry is a bonus-action feature after the Attack action, not another attack
-- within the Attack action. The normal Extra Attack receipt trigger must leave it
-- to the class-feature spend below.
DO $patch_attack_action_receipt_trigger$
DECLARE
  v_definition text;
  v_old text:=E'BEGIN\n  IF OLD.v5_combat_applied_at IS NOT NULL OR NEW.v5_combat_applied_at IS NULL THEN';
  v_new text:=E'BEGIN\n  IF coalesce(NEW.result->>''monk_flurry'',''false'')=''true'' THEN\n    RETURN NEW;\n  END IF;\n  IF OLD.v5_combat_applied_at IS NOT NULL OR NEW.v5_combat_applied_at IS NULL THEN';
BEGIN
  SELECT pg_get_functiondef(
    'gm_combat.consume_attack_action_before_receipt_apply_v1()'::regprocedure
  ) INTO v_definition;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_ATTACK_TRIGGER_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_attack_action_receipt_trigger$;

-- Extend the Combat Owner to apply both strike effects in a single transaction,
-- then spend one Ki and the bonus action before the receipt is marked applied.
DO $patch_monk_flurry_combat_owner$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_COMBAT_OWNER_REQUIRED';
  END IF;
  SELECT pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  ) INTO v_definition;

  v_old:=E'  v_sneak_attack_used boolean;\nBEGIN';
  v_new:=E'  v_sneak_attack_used boolean;\n'
    ||E'  v_monk_flurry boolean:=false;\n'
    ||E'  v_flurry_attack jsonb;\n'
    ||E'  v_flurry_target gm_combat.combatant_states%ROWTYPE;\n'
    ||E'  v_flurry_count integer:=0;\n'
    ||E'  v_flurry_total integer:=0;\n'
    ||E'  v_flurry_hits integer:=0;\n'
    ||E'  v_turn gm_combat.turn_economy%ROWTYPE;\n'
    ||E'  v_ki_resource gm_s02.class_feature_resources%ROWTYPE;\n'
    ||E'  v_monk_level integer;\n'
    ||E'  v_ki_remaining integer;\n'
    ||E'  v_new_ki_state jsonb;\nBEGIN';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_OWNER_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_attack:=v_receipt.result;\n  IF v_attack->>''roll_kind''<>''weapon_attack''';
  v_new:=E'  v_attack:=v_receipt.result;\n'
    ||E'  IF coalesce(v_attack->>''monk_flurry'',''false'') NOT IN (''true'',''false'') THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''V5_S02_MONK_FLURRY_FLAG_INVALID'');\n'
    ||E'  END IF;\n'
    ||E'  v_monk_flurry:=coalesce((v_attack->>''monk_flurry'')::boolean,false);\n'
    ||E'  IF v_attack->>''roll_kind''<>''weapon_attack''';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  -- Zero damage records a resolved miss without changing HP. A hit uses the\n'
    ||E'  -- already-rolled total; the Combat Owner still applies defenses and temp HP.\n'
    ||E'  v_effects:=jsonb_build_array(jsonb_build_object(\n'
    ||E'    ''type'',''damage'',\n'
    ||E'    ''target_actor_id'',v_target.actor_id,\n'
    ||E'    ''source_actor_id'',p_member_id::text,\n'
    ||E'    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,\n'
    ||E'    ''damage_type'',v_damage_type,\n'
    ||E'    ''magical'',v_magical,\n'
    ||E'    ''critical'',coalesce((v_attack->>''critical'')::boolean,false)\n'
    ||E'  ));';
  v_new:=E'  IF v_monk_flurry THEN\n'
    ||E'    IF jsonb_typeof(v_attack->''monk_flurry_attacks'') IS DISTINCT FROM ''array''\n'
    ||E'       OR jsonb_array_length(v_attack->''monk_flurry_attacks'')<>2\n'
    ||E'       OR coalesce(v_attack->>''monk_level'','''') !~ ''^[2-9][0-9]?$'' THEN\n'
    ||E'      RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''V5_S02_MONK_FLURRY_RECEIPT_INVALID'');\n'
    ||E'    END IF;\n'
    ||E'    v_monk_level:=(v_attack->>''monk_level'')::integer;\n'
    ||E'    IF v_monk_level NOT BETWEEN 2 AND 20\n'
    ||E'       OR coalesce(v_binding.approved_sheet->>''class'','''') NOT IN (''Monk'',''monk'',''Keşiş'',''Keşiş'')\n'
    ||E'       OR coalesce(v_binding.approved_sheet->>''level'','''') !~ ''^[1-9][0-9]?$''\n'
    ||E'       OR (v_binding.approved_sheet->>''level'')::integer<>v_monk_level\n'
    ||E'       OR coalesce((v_attack->>''damage_magical'')::boolean,false)<>(v_monk_level>=6) THEN\n'
    ||E'      RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''V5_S02_MONK_FLURRY_CLASS_OR_LEVEL_INVALID'');\n'
    ||E'    END IF;\n'
    ||E'    v_effects:=''[]''::jsonb;\n'
    ||E'    FOR v_flurry_attack IN SELECT value FROM jsonb_array_elements(v_attack->''monk_flurry_attacks'') LOOP\n'
    ||E'      IF jsonb_typeof(v_flurry_attack) IS DISTINCT FROM ''object''\n'
    ||E'         OR nullif(v_flurry_attack->>''target_actor_id'','''') IS NULL\n'
    ||E'         OR coalesce(v_flurry_attack->>''hit'','''') NOT IN (''true'',''false'')\n'
    ||E'         OR coalesce(v_flurry_attack->>''critical'','''') NOT IN (''true'',''false'')\n'
    ||E'         OR coalesce(v_flurry_attack->>''damage_total'','''') !~ ''^[0-9]{1,5}$''\n'
    ||E'         OR v_flurry_attack->>''damage_type''<>''bludgeoning''\n'
    ||E'         OR coalesce((v_flurry_attack->>''damage_magical'')::boolean,false)<>(v_monk_level>=6) THEN\n'
    ||E'        RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''V5_S02_MONK_FLURRY_STRIKE_INVALID'');\n'
    ||E'      END IF;\n'
    ||E'      SELECT * INTO v_flurry_target FROM gm_combat.combatant_states\n'
    ||E'       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n'
    ||E'         AND actor_id=v_flurry_attack->>''target_actor_id'' FOR UPDATE;\n'
    ||E'      IF NOT FOUND OR v_flurry_target.hit_points<=0\n'
    ||E'         OR v_flurry_attack->>''target_actor_id''=p_member_id::text THEN\n'
    ||E'        RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_S02_MONK_FLURRY_TARGET_CHANGED'');\n'
    ||E'      END IF;\n'
    ||E'      v_effects:=v_effects||jsonb_build_array(jsonb_build_object(\n'
    ||E'        ''type'',''damage'',''target_actor_id'',v_flurry_target.actor_id,\n'
    ||E'        ''source_actor_id'',p_member_id::text,\n'
    ||E'        ''amount'',CASE WHEN (v_flurry_attack->>''hit'')::boolean THEN (v_flurry_attack->>''damage_total'')::integer ELSE 0 END,\n'
    ||E'        ''damage_type'',''bludgeoning'',''magical'',v_monk_level>=6,\n'
    ||E'        ''critical'',(v_flurry_attack->>''critical'')::boolean\n'
    ||E'      ));\n'
    ||E'      v_flurry_count:=v_flurry_count+1;\n'
    ||E'      IF (v_flurry_attack->>''hit'')::boolean THEN\n'
    ||E'        v_flurry_hits:=v_flurry_hits+1;\n'
    ||E'        v_flurry_total:=v_flurry_total+(v_flurry_attack->>''damage_total'')::integer;\n'
    ||E'      END IF;\n'
    ||E'    END LOOP;\n'
    ||E'    IF v_flurry_count<>2 OR v_flurry_total<>(v_attack->>''damage_total'')::integer\n'
    ||E'       OR (v_flurry_hits>0) IS DISTINCT FROM (v_attack->>''hit'')::boolean THEN\n'
    ||E'      RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''V5_S02_MONK_FLURRY_TOTAL_MISMATCH'');\n'
    ||E'    END IF;\n'
    ||E'    v_hit:=v_flurry_hits>0;\n'
    ||E'    v_damage:=v_flurry_total;\n'
    ||E'    v_damage_type:=''bludgeoning'';\n'
    ||E'    v_magical:=v_monk_level>=6;\n'
    ||E'  ELSE\n'
    ||E'    -- Zero damage records a resolved miss without changing HP. A hit uses the\n'
    ||E'    -- already-rolled total; the Combat Owner still applies defenses and temp HP.\n'
    ||E'    v_effects:=jsonb_build_array(jsonb_build_object(\n'
    ||E'      ''type'',''damage'',''target_actor_id'',v_target.actor_id,\n'
    ||E'      ''source_actor_id'',p_member_id::text,\n'
    ||E'      ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,\n'
    ||E'      ''damage_type'',v_damage_type,''magical'',v_magical,\n'
    ||E'      ''critical'',coalesce((v_attack->>''critical'')::boolean,false)\n'
    ||E'    ));\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_OWNER_EFFECT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_ammunition_instance_id:=nullif(v_attack->>''ammunition_instance_id'','''');';
  v_new:=E'  IF v_monk_flurry THEN\n'
    ||E'    SELECT * INTO v_turn FROM gm_combat.turn_economy\n'
    ||E'     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text\n'
    ||E'     FOR UPDATE;\n'
    ||E'    IF NOT FOUND OR v_turn.actor_id<>p_member_id::text\n'
    ||E'       OR v_turn.turn_id::text IS DISTINCT FROM (v_attack->>''turn_id'')\n'
    ||E'       OR NOT v_turn.action_used OR v_turn.attack_action_attacks_remaining<>0\n'
    ||E'       OR v_turn.bonus_action_used THEN\n'
    ||E'      RAISE EXCEPTION ''V5_S02_MONK_FLURRY_BONUS_ACTION_OR_ATTACK_STATE_CHANGED'';\n'
    ||E'    END IF;\n'
    ||E'    SELECT * INTO v_ki_resource FROM gm_s02.class_feature_resources\n'
    ||E'     WHERE room_id=p_room_id AND member_id=p_member_id AND feature_key=''monk_ki''\n'
    ||E'     FOR UPDATE;\n'
    ||E'    IF NOT FOUND OR v_ki_resource.source_revision IS DISTINCT FROM v_binding.revision\n'
    ||E'       OR v_ki_resource.maximum_uses IS DISTINCT FROM v_monk_level\n'
    ||E'       OR v_ki_resource.reset_kind<>''short_or_long_rest''\n'
    ||E'       OR v_ki_resource.uses_remaining<1 THEN\n'
    ||E'      RAISE EXCEPTION ''V5_S02_MONK_FLURRY_KI_NO_LONGER_AVAILABLE'';\n'
    ||E'    END IF;\n'
    ||E'    v_ki_remaining:=v_ki_resource.uses_remaining-1;\n'
    ||E'    UPDATE gm_s02.class_feature_resources SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()\n'
    ||E'     WHERE room_id=p_room_id AND member_id=p_member_id AND feature_key=''monk_ki'';\n'
    ||E'    UPDATE gm_combat.turn_economy SET bonus_action_used=true,revision=revision+1,updated_at=clock_timestamp()\n'
    ||E'     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text\n'
    ||E'       AND bonus_action_used=false;\n'
    ||E'    IF NOT FOUND THEN RAISE EXCEPTION ''V5_S02_MONK_FLURRY_BONUS_ACTION_ATOMIC_SPEND_FAILED''; END IF;\n'
    ||E'    SELECT character INTO v_player_character FROM public.dnd_players\n'
    ||E'     WHERE id=p_member_id AND room_id=p_room_id AND role=''player'' FOR UPDATE;\n'
    ||E'    IF v_player_character IS NULL THEN RAISE EXCEPTION ''V5_S02_MONK_FLURRY_PLAYER_CHARACTER_MISSING''; END IF;\n'
    ||E'    v_new_ki_state:=jsonb_build_object(''max'',v_monk_level,''current'',v_ki_remaining,''recharge'',''short_or_long_rest'');\n'
    ||E'    v_player_character:=jsonb_set(v_player_character,''{classResources}'',\n'
    ||E'      coalesce(v_player_character->''classResources'',''{}''::jsonb)||jsonb_build_object(''monk.ki'',v_new_ki_state),true);\n'
    ||E'    UPDATE public.dnd_players SET character=v_player_character WHERE id=p_member_id AND room_id=p_room_id AND role=''player'';\n'
    ||E'    IF NOT FOUND THEN RAISE EXCEPTION ''V5_S02_MONK_FLURRY_PLAYER_SYNC_FAILED''; END IF;\n'
    ||E'    v_approved_sheet:=jsonb_set(v_binding.approved_sheet,''{classResources}'',\n'
    ||E'      coalesce(v_binding.approved_sheet->''classResources'',''{}''::jsonb)||jsonb_build_object(''monk.ki'',v_new_ki_state),true);\n'
    ||E'    UPDATE gm_s02.bindings SET approved_sheet=v_approved_sheet\n'
    ||E'     WHERE room_id=p_room_id AND member_id=p_member_id AND approved_revision=revision;\n'
    ||E'    IF NOT FOUND THEN RAISE EXCEPTION ''V5_S02_MONK_FLURRY_APPROVED_SHEET_SYNC_FAILED''; END IF;\n'
    ||E'    UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(\n'
    ||E'      coalesce(resource_snapshot,''{}''::jsonb),''{monk_ki}'',\n'
    ||E'      jsonb_build_object(''current'',v_ki_remaining,''maximum'',v_monk_level,\n'
    ||E'        ''recharge'',''short_or_long_rest'',''last_spent_turn_id'',v_turn.turn_id),true),\n'
    ||E'      state_revision=state_revision+1,updated_at=clock_timestamp()\n'
    ||E'     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text;\n'
    ||E'    IF NOT FOUND THEN RAISE EXCEPTION ''V5_S02_MONK_FLURRY_COMBATANT_RESOURCE_SYNC_FAILED''; END IF;\n'
    ||E'    v_result:=v_result||jsonb_build_object(''monk_flurry'',true,''ki_spent'',1,\n'
    ||E'      ''ki_remaining'',v_ki_remaining,''ki_maximum'',v_monk_level,\n'
    ||E'      ''bonus_action_used'',true,''feature_outcome'',''flurry_of_blows'');\n'
    ||E'  END IF;\n'
    ||E'  v_ammunition_instance_id:=nullif(v_attack->>''ammunition_instance_id'','''');';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_FLURRY_OWNER_SPEND_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_monk_flurry_combat_owner$;

COMMIT;
