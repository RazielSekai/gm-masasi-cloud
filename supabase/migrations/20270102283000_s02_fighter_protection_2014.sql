-- D&D 5e 2014 Fighter Protection Fighting Style.
-- A shield-bearing Fighter may spend their reaction to impose disadvantage
-- on an unresolved attack against another creature within 5 feet, provided
-- the attacker is visible and the attack has not been applied by the GM.
BEGIN;

CREATE OR REPLACE FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(p_style text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT coalesce(lower(btrim(p_style)) IN (
    'archery','defense','dueling','great_weapon_fighting',
    'protection','two_weapon_fighting'
  ),false)
$fn$;

CREATE OR REPLACE FUNCTION gm_s02.character_has_protection_fighting_style_2014(p_character jsonb)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT CASE
    WHEN jsonb_typeof(p_character->'fighterFightingStyles')='array'
      THEN EXISTS (
        SELECT 1 FROM jsonb_array_elements_text(p_character->'fighterFightingStyles') style(value)
         WHERE lower(btrim(style.value))='protection'
      )
    ELSE false
  END
$fn$;

CREATE OR REPLACE FUNCTION gm_s02.character_has_equipped_shield_2014(p_character jsonb)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_items jsonb:=CASE
    WHEN jsonb_typeof(p_character #> '{inventoryState,items}')='array'
      THEN p_character #> '{inventoryState,items}'
    ELSE '[]'::jsonb
  END;
  v_item jsonb;
  v_snapshot jsonb;
  v_applied jsonb;
  v_requires_attunement boolean;
  v_quantity numeric;
BEGIN
  IF jsonb_typeof(p_character) IS DISTINCT FROM 'object' THEN RETURN false; END IF;
  FOR v_item IN SELECT value FROM jsonb_array_elements(v_items)
  LOOP
    IF v_item->>'equippedSlot'<>'shield' THEN CONTINUE; END IF;
    v_quantity:=1;
    IF coalesce(v_item->>'quantity','') ~ '^-?[0-9]+(\.[0-9]+)?$' THEN
      v_quantity:=(v_item->>'quantity')::numeric;
    END IF;
    IF v_quantity<=0 THEN CONTINUE; END IF;
    v_snapshot:=CASE WHEN jsonb_typeof(v_item->'snapshot')='object'
      THEN v_item->'snapshot' ELSE '{}'::jsonb END;
    v_applied:=CASE WHEN jsonb_typeof(v_item->'appliedEffects')='object'
      THEN v_item->'appliedEffects' ELSE '{}'::jsonb END;
    v_requires_attunement:=
      coalesce(v_snapshot->>'attunementRequired','false')='true'
      OR coalesce(v_snapshot #>> '{effects,requiresAttunement}','false')='true'
      OR coalesce(v_applied->>'requiresAttunement','false')='true';
    IF v_requires_attunement AND coalesce(v_item->>'attuned','false')<>'true' THEN
      CONTINUE;
    END IF;
    RETURN true;
  END LOOP;
  RETURN false;
END;
$fn$;

CREATE OR REPLACE FUNCTION gm_s02.resolve_fighter_protection_roll_2014(
  p_result jsonb,
  p_new_die integer
) RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_mode text;
  v_old_natural integer;
  v_new_natural integer;
  v_modifier integer;
  v_target_ac integer;
  v_reduction integer:=0;
  v_new_total integer;
  v_new_hit boolean;
  v_old_critical boolean;
  v_new_critical boolean;
  v_dice jsonb;
  v_result jsonb;
  v_weapon_dice jsonb;
  v_sneak_dice jsonb;
  v_weapon_base_count integer:=0;
  v_sneak_base_count integer:=0;
  v_weapon_kept jsonb:='[]'::jsonb;
  v_weapon_discarded jsonb:='[]'::jsonb;
  v_sneak_kept jsonb:='[]'::jsonb;
  v_sneak_discarded jsonb:='[]'::jsonb;
  v_weapon_kept_sum integer:=0;
  v_weapon_discarded_sum integer:=0;
  v_sneak_kept_sum integer:=0;
  v_sneak_discarded_sum integer:=0;
  v_old_damage integer:=0;
  v_new_damage integer:=0;
BEGIN
  IF jsonb_typeof(p_result) IS DISTINCT FROM 'object'
     OR p_result->>'roll_kind'<>'weapon_attack'
     OR p_result->>'hit' IS DISTINCT FROM 'true'
     OR p_result->>'damage_applied' IS DISTINCT FROM 'false'
     OR p_result ? 'fighter_protection_applied'
     OR coalesce(p_result->>'natural','') !~ '^(2|[3-9]|1[0-9]|20)$'
     OR coalesce(p_result->>'modifier','') !~ '^-?[0-9]{1,5}$'
     OR coalesce(p_result->>'target_ac','') !~ '^[0-9]{1,3}$'
     OR coalesce(p_result->>'total','') !~ '^-?[0-9]{1,5}$'
     OR coalesce(p_result->>'damage_total','') !~ '^[0-9]{1,5}$'
     OR jsonb_typeof(p_result->'dice') IS DISTINCT FROM 'array'
     OR jsonb_typeof(coalesce(p_result->'damage_dice','[]'::jsonb)) IS DISTINCT FROM 'array'
     OR jsonb_typeof(coalesce(p_result->'sneak_attack_dice','[]'::jsonb)) IS DISTINCT FROM 'array'
     OR p_new_die NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RESULT_INVALID';
  END IF;

  v_mode:=lower(coalesce(p_result->>'mode',''));
  IF v_mode NOT IN ('normal','advantage') THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_NO_ADDITIONAL_DISADVANTAGE';
  END IF;

  v_old_natural:=(p_result->>'natural')::integer;
  v_modifier:=(p_result->>'modifier')::integer;
  v_target_ac:=(p_result->>'target_ac')::integer;
  v_old_damage:=(p_result->>'damage_total')::integer;
  v_old_critical:=coalesce((p_result->>'critical')::boolean,false);
  IF coalesce(p_result->>'cutting_words_reduction','') ~ '^[0-9]{1,5}$' THEN
    v_reduction:=(p_result->>'cutting_words_reduction')::integer;
  END IF;

  IF v_mode='normal' THEN
    v_new_natural:=least(v_old_natural,p_new_die);
    v_dice:=jsonb_build_array(v_old_natural,p_new_die);
  ELSE
    -- Advantage and disadvantage cancel: use a fresh, single d20.
    v_new_natural:=p_new_die;
    v_dice:=jsonb_build_array(p_new_die);
  END IF;

  v_new_total:=v_new_natural+v_modifier-v_reduction;
  v_new_hit:=(v_new_natural<>1 AND (v_new_natural=20 OR v_new_total>=v_target_ac));
  v_new_critical:=v_new_natural=20;
  v_weapon_dice:=coalesce(p_result->'damage_dice','[]'::jsonb);
  v_sneak_dice:=coalesce(p_result->'sneak_attack_dice','[]'::jsonb);

  IF NOT v_new_hit THEN
    v_new_damage:=0;
    v_result:=p_result||jsonb_build_object(
      'dice',v_dice,'natural',v_new_natural,
      'natural_20',v_new_natural=20,'natural_1',v_new_natural=1,
      'total',v_new_total,'mode',CASE WHEN v_mode='normal' THEN 'disadvantage' ELSE 'normal' END,
      'hit',false,'critical',false,
      'damage_dice','[]'::jsonb,'damage_dice_total',0,
      'sneak_attack_dice','[]'::jsonb,'sneak_attack_dice_total',0,
      'sneak_attack_applied',false,'sneak_attack_dice_count',0,
      'damage_total',v_new_damage,'damage_applied',false,
      'fighter_protection_discarded_damage_dice',v_weapon_dice,
      'fighter_protection_discarded_sneak_attack_dice',v_sneak_dice,
      'fighter_protection_applied',true,
      'fighter_protection_new_die',p_new_die,
      'fighter_protection_previous_mode',v_mode,
      'fighter_protection_previous_natural',v_old_natural,
      'fighter_protection_previous_total',p_result->>'total'
    );
    RETURN v_result;
  END IF;

  IF v_old_critical AND NOT v_new_critical THEN
    IF mod(jsonb_array_length(v_weapon_dice),2)<>0
       OR mod(jsonb_array_length(v_sneak_dice),2)<>0 THEN
      RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_DICE_SHAPE_INVALID';
    END IF;
    v_weapon_base_count:=jsonb_array_length(v_weapon_dice)/2;
    v_sneak_base_count:=coalesce(
      nullif(p_result->>'sneak_attack_base_dice_count','')::integer,
      jsonb_array_length(v_sneak_dice)/2
    );
    IF v_sneak_base_count<0 OR v_sneak_base_count>jsonb_array_length(v_sneak_dice)/2 THEN
      RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_SNEAK_ATTACK_BASE_COUNT_INVALID';
    END IF;

    SELECT
      coalesce(jsonb_agg(to_jsonb(d.value::integer) ORDER BY d.ordinality)
        FILTER (WHERE d.ordinality<=v_weapon_base_count),'[]'::jsonb),
      coalesce(sum(d.value::integer) FILTER (WHERE d.ordinality<=v_weapon_base_count),0),
      coalesce(jsonb_agg(to_jsonb(d.value::integer) ORDER BY d.ordinality)
        FILTER (WHERE d.ordinality>v_weapon_base_count),'[]'::jsonb),
      coalesce(sum(d.value::integer) FILTER (WHERE d.ordinality>v_weapon_base_count),0)
    INTO v_weapon_kept,v_weapon_kept_sum,v_weapon_discarded,v_weapon_discarded_sum
    FROM jsonb_array_elements_text(v_weapon_dice) WITH ORDINALITY d(value,ordinality);

    SELECT
      coalesce(jsonb_agg(to_jsonb(d.value::integer) ORDER BY d.ordinality)
        FILTER (WHERE d.ordinality<=v_sneak_base_count),'[]'::jsonb),
      coalesce(sum(d.value::integer) FILTER (WHERE d.ordinality<=v_sneak_base_count),0),
      coalesce(jsonb_agg(to_jsonb(d.value::integer) ORDER BY d.ordinality)
        FILTER (WHERE d.ordinality>v_sneak_base_count),'[]'::jsonb),
      coalesce(sum(d.value::integer) FILTER (WHERE d.ordinality>v_sneak_base_count),0)
    INTO v_sneak_kept,v_sneak_kept_sum,v_sneak_discarded,v_sneak_discarded_sum
    FROM jsonb_array_elements_text(v_sneak_dice) WITH ORDINALITY d(value,ordinality);

    v_new_damage:=greatest(0,v_old_damage-v_weapon_discarded_sum-v_sneak_discarded_sum);
    v_result:=p_result||jsonb_build_object(
      'dice',v_dice,'natural',v_new_natural,
      'natural_20',v_new_natural=20,'natural_1',v_new_natural=1,
      'total',v_new_total,'mode',CASE WHEN v_mode='normal' THEN 'disadvantage' ELSE 'normal' END,
      'hit',true,'critical',false,
      'damage_dice',v_weapon_kept,'damage_dice_total',v_weapon_kept_sum,
      'sneak_attack_dice',v_sneak_kept,'sneak_attack_dice_total',v_sneak_kept_sum,
      'sneak_attack_dice_count',v_sneak_base_count,
      'damage_total',v_new_damage,'damage_applied',false,
      'fighter_protection_discarded_damage_dice',v_weapon_discarded,
      'fighter_protection_discarded_sneak_attack_dice',v_sneak_discarded,
      'fighter_protection_applied',true,
      'fighter_protection_new_die',p_new_die,
      'fighter_protection_previous_mode',v_mode,
      'fighter_protection_previous_natural',v_old_natural,
      'fighter_protection_previous_total',p_result->>'total'
    );
    RETURN v_result;
  END IF;

  v_result:=p_result||jsonb_build_object(
    'dice',v_dice,'natural',v_new_natural,
    'natural_20',v_new_natural=20,'natural_1',v_new_natural=1,
    'total',v_new_total,'mode',CASE WHEN v_mode='normal' THEN 'disadvantage' ELSE 'normal' END,
    'hit',true,'critical',v_new_critical,
    'damage_applied',false,
    'fighter_protection_applied',true,
    'fighter_protection_new_die',p_new_die,
    'fighter_protection_previous_mode',v_mode,
    'fighter_protection_previous_natural',v_old_natural,
    'fighter_protection_previous_total',p_result->>'total'
  );
  RETURN v_result;
END;
$fn$;

CREATE OR REPLACE FUNCTION gm_s02.extend_fighter_protection_critical_damage_2014(
  p_result jsonb,
  p_extra_weapon_dice jsonb,
  p_extra_sneak_dice jsonb,
  p_gwf_rerolls jsonb
) RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_formula text;
  v_match text[];
  v_weapon_count integer:=0;
  v_weapon_sides integer:=0;
  v_sneak_count integer:=0;
  v_weapon_sum integer:=0;
  v_sneak_sum integer:=0;
  v_old_damage integer:=0;
  v_old_weapon_sum integer:=0;
  v_old_sneak_sum integer:=0;
  v_gwf_active boolean:=false;
  v_result jsonb;
BEGIN
  IF jsonb_typeof(p_result) IS DISTINCT FROM 'object'
     OR p_result->>'critical' IS DISTINCT FROM 'true'
     OR p_result->>'fighter_protection_applied' IS DISTINCT FROM 'true'
     OR p_result->>'fighter_protection_previous_mode' IS DISTINCT FROM 'advantage'
     OR coalesce(p_result->>'fighter_protection_previous_natural','')='20'
     OR p_result->>'natural' IS DISTINCT FROM '20'
     OR p_result ? 'fighter_protection_critical_dice_added'
     OR jsonb_typeof(coalesce(p_result->'damage_dice','[]'::jsonb)) IS DISTINCT FROM 'array'
     OR jsonb_typeof(coalesce(p_result->'sneak_attack_dice','[]'::jsonb)) IS DISTINCT FROM 'array'
     OR jsonb_typeof(coalesce(p_extra_weapon_dice,'[]'::jsonb)) IS DISTINCT FROM 'array'
     OR jsonb_typeof(coalesce(p_extra_sneak_dice,'[]'::jsonb)) IS DISTINCT FROM 'array'
     OR jsonb_typeof(coalesce(p_gwf_rerolls,'[]'::jsonb)) IS DISTINCT FROM 'array'
     OR coalesce(p_result->>'damage_total','') !~ '^[0-9]{1,6}
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
ALTER FUNCTION gm_s02.extend_fighter_protection_critical_damage_2014(jsonb,jsonb,jsonb,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.extend_fighter_protection_critical_damage_2014(jsonb,jsonb,jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
  v_formula text;
  v_match text[];
  v_weapon_count integer:=0;
  v_weapon_sides integer:=0;
  v_sneak_count integer:=0;
  v_extra_weapon_dice jsonb:='[]'::jsonb;
  v_extra_sneak_dice jsonb:='[]'::jsonb;
  v_gwf_rerolls jsonb:='[]'::jsonb;
  v_gwf_die_result jsonb;
  v_natural_die integer;
  v_ordinality integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);

  -- Protection cancels advantage. If the replacement die is a natural 20,
  -- promote the attack to a critical hit and roll the additional weapon/Sneak
  -- Attack dice. Great Weapon Fighting also applies to the extra weapon dice.
  IF v_result->>'critical'='true'
     AND v_result->>'fighter_protection_previous_mode'='advantage'
     AND coalesce(v_result->>'fighter_protection_previous_natural','')<>'20' THEN
    v_formula:=coalesce(v_result->>'damage_dice_formula','');
    IF v_formula='1+STR' THEN
      v_weapon_count:=0;
      v_weapon_sides:=0;
    ELSE
      v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d([2-9][0-9]*)
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;

     OR coalesce(p_result->>'damage_dice_total','') !~ '^[0-9]{1,6}
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;

     OR coalesce(p_result->>'sneak_attack_dice_total','0') !~ '^[0-9]{1,6}
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_PROMOTION_INPUT_INVALID';
  END IF;

  v_formula:=coalesce(p_result->>'damage_dice_formula','');
  IF v_formula='1+STR' THEN
    v_weapon_count:=0;
    v_weapon_sides:=0;
  ELSE
    v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d([2-9][0-9]*)
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;
);
    IF v_match IS NULL THEN
      RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_DAMAGE_FORMULA_INVALID';
    END IF;
    v_weapon_count:=v_match[1]::integer;
    v_weapon_sides:=v_match[2]::integer;
    IF v_weapon_count>10 OR v_weapon_sides NOT IN (4,6,8,10,12,20) THEN
      RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_DAMAGE_FORMULA_INVALID';
    END IF;
  END IF;

  v_gwf_active:=coalesce(p_result->>'great_weapon_fighting_eligible','false')='true';
  IF jsonb_array_length(coalesce(p_extra_weapon_dice,'[]'::jsonb))<>v_weapon_count
     OR (jsonb_array_length(coalesce(p_gwf_rerolls,'[]'::jsonb))>0 AND NOT v_gwf_active) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_WEAPON_DICE_COUNT_INVALID';
  END IF;

  v_sneak_count:=CASE WHEN coalesce(p_result->>'sneak_attack_applied','false')='true'
    THEN coalesce(nullif(p_result->>'sneak_attack_base_dice_count','')::integer,0)
    ELSE 0 END;
  IF v_sneak_count<0 OR v_sneak_count>20
     OR jsonb_array_length(coalesce(p_extra_sneak_dice,'[]'::jsonb))<>v_sneak_count THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_SNEAK_DICE_COUNT_INVALID';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements_text(coalesce(p_extra_weapon_dice,'[]'::jsonb)) d(value)
    WHERE d.value !~ '^[0-9]{1,3}
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR d.value::integer NOT BETWEEN 1 AND greatest(v_weapon_sides,1)
  ) OR EXISTS (
    SELECT 1 FROM jsonb_array_elements_text(coalesce(p_extra_sneak_dice,'[]'::jsonb)) d(value)
    WHERE d.value !~ '^[0-9]{1,3}
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;
 OR d.value::integer NOT BETWEEN 1 AND 6
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_EXTRA_DIE_INVALID';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(p_gwf_rerolls,'[]'::jsonb)) r(value)
    WHERE jsonb_typeof(r.value) IS DISTINCT FROM 'object'
       OR coalesce(r.value->>'discarded','') !~ '^[12]
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(r.value->>'used','') !~ '^[0-9]{1,3}
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR (r.value->>'used')::integer NOT BETWEEN 1 AND greatest(v_weapon_sides,1)
       OR coalesce(r.value->>'die_sides','') !~ '^[0-9]{1,3}
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR (r.value->>'die_sides')::integer<>v_weapon_sides
       OR r.value->>'rerolled' IS DISTINCT FROM 'true'
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_GWF_REROLL_INVALID';
  END IF;

  SELECT coalesce(sum(value::integer),0)
    INTO v_weapon_sum
    FROM jsonb_array_elements_text(coalesce(p_extra_weapon_dice,'[]'::jsonb)) d(value);
  SELECT coalesce(sum(value::integer),0)
    INTO v_sneak_sum
    FROM jsonb_array_elements_text(coalesce(p_extra_sneak_dice,'[]'::jsonb)) d(value);
  v_old_damage:=(p_result->>'damage_total')::integer;
  v_old_weapon_sum:=(p_result->>'damage_dice_total')::integer;
  v_old_sneak_sum:=coalesce(nullif(p_result->>'sneak_attack_dice_total','')::integer,0);

  v_result:=p_result||jsonb_build_object(
    'damage_dice',coalesce(p_result->'damage_dice','[]'::jsonb)||coalesce(p_extra_weapon_dice,'[]'::jsonb),
    'damage_dice_total',v_old_weapon_sum+v_weapon_sum,
    'sneak_attack_dice',coalesce(p_result->'sneak_attack_dice','[]'::jsonb)||coalesce(p_extra_sneak_dice,'[]'::jsonb),
    'sneak_attack_dice_total',v_old_sneak_sum+v_sneak_sum,
    'sneak_attack_dice_count',v_sneak_count*2,
    'damage_total',v_old_damage+v_weapon_sum+v_sneak_sum,
    'great_weapon_fighting_rerolls',
      coalesce(p_result->'great_weapon_fighting_rerolls','[]'::jsonb)||coalesce(p_gwf_rerolls,'[]'::jsonb),
    'fighter_protection_critical_dice_added',true,
    'fighter_protection_critical_weapon_bonus_dice',coalesce(p_extra_weapon_dice,'[]'::jsonb),
    'fighter_protection_critical_sneak_bonus_dice',coalesce(p_extra_sneak_dice,'[]'::jsonb)
  );
  RETURN v_result;
END;
$fn$;

CREATE TABLE gm_s02.fighter_protection_receipts_2014 (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;
);
      IF v_match IS NULL THEN
        RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_DAMAGE_FORMULA_INVALID';
      END IF;
      v_weapon_count:=v_match[1]::integer;
      v_weapon_sides:=v_match[2]::integer;
      IF v_weapon_count>10 OR v_weapon_sides NOT IN (4,6,8,10,12,20) THEN
        RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_DAMAGE_FORMULA_INVALID';
      END IF;
    END IF;
    v_sneak_count:=CASE WHEN coalesce(v_result->>'sneak_attack_applied','false')='true'
      THEN coalesce(nullif(v_result->>'sneak_attack_base_dice_count','')::integer,0)
      ELSE 0 END;
    IF v_sneak_count<0 OR v_sneak_count>20 THEN
      RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_SNEAK_DICE_COUNT_INVALID';
    END IF;

    FOR v_ordinality IN 1..v_weapon_count LOOP
      v_natural_die:=1+floor(random()*v_weapon_sides)::integer;
      IF coalesce(v_result->>'great_weapon_fighting_eligible','false')='true'
         AND v_natural_die IN (1,2) THEN
        v_gwf_die_result:=gm_s02.resolve_great_weapon_fighting_die_2014(
          v_natural_die,1+floor(random()*v_weapon_sides)::integer,v_weapon_sides
        );
        v_gwf_rerolls:=v_gwf_rerolls||jsonb_build_array(v_gwf_die_result);
        v_natural_die:=(v_gwf_die_result->>'used')::integer;
      END IF;
      v_extra_weapon_dice:=v_extra_weapon_dice||jsonb_build_array(v_natural_die);
    END LOOP;
    FOR v_ordinality IN 1..v_sneak_count LOOP
      v_extra_sneak_dice:=v_extra_sneak_dice||jsonb_build_array(1+floor(random()*6)::integer);
    END LOOP;

    v_result:=gm_s02.extend_fighter_protection_critical_damage_2014(
      v_result,v_extra_weapon_dice,v_extra_sneak_dice,v_gwf_rerolls
    );
  END IF;
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;

     OR coalesce(p_result->>'damage_dice_total','') !~ '^[0-9]{1,6}
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;

     OR coalesce(p_result->>'sneak_attack_dice_total','0') !~ '^[0-9]{1,6}
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_PROMOTION_INPUT_INVALID';
  END IF;

  v_formula:=coalesce(p_result->>'damage_dice_formula','');
  IF v_formula='1+STR' THEN
    v_weapon_count:=0;
    v_weapon_sides:=0;
  ELSE
    v_match:=regexp_match(v_formula,'^([1-9][0-9]?)d([2-9][0-9]*)
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;
);
    IF v_match IS NULL THEN
      RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_DAMAGE_FORMULA_INVALID';
    END IF;
    v_weapon_count:=v_match[1]::integer;
    v_weapon_sides:=v_match[2]::integer;
    IF v_weapon_count>10 OR v_weapon_sides NOT IN (4,6,8,10,12,20) THEN
      RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_DAMAGE_FORMULA_INVALID';
    END IF;
  END IF;

  v_gwf_active:=coalesce(p_result->>'great_weapon_fighting_eligible','false')='true';
  IF jsonb_array_length(coalesce(p_extra_weapon_dice,'[]'::jsonb))<>v_weapon_count
     OR (jsonb_array_length(coalesce(p_gwf_rerolls,'[]'::jsonb))>0 AND NOT v_gwf_active) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_WEAPON_DICE_COUNT_INVALID';
  END IF;

  v_sneak_count:=CASE WHEN coalesce(p_result->>'sneak_attack_applied','false')='true'
    THEN coalesce(nullif(p_result->>'sneak_attack_base_dice_count','')::integer,0)
    ELSE 0 END;
  IF v_sneak_count<0 OR v_sneak_count>20
     OR jsonb_array_length(coalesce(p_extra_sneak_dice,'[]'::jsonb))<>v_sneak_count THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_SNEAK_DICE_COUNT_INVALID';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements_text(coalesce(p_extra_weapon_dice,'[]'::jsonb)) d(value)
    WHERE d.value !~ '^[0-9]{1,3}
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR d.value::integer NOT BETWEEN 1 AND greatest(v_weapon_sides,1)
  ) OR EXISTS (
    SELECT 1 FROM jsonb_array_elements_text(coalesce(p_extra_sneak_dice,'[]'::jsonb)) d(value)
    WHERE d.value !~ '^[0-9]{1,3}
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;
 OR d.value::integer NOT BETWEEN 1 AND 6
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_EXTRA_DIE_INVALID';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(p_gwf_rerolls,'[]'::jsonb)) r(value)
    WHERE jsonb_typeof(r.value) IS DISTINCT FROM 'object'
       OR coalesce(r.value->>'discarded','') !~ '^[12]
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(r.value->>'used','') !~ '^[0-9]{1,3}
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR (r.value->>'used')::integer NOT BETWEEN 1 AND greatest(v_weapon_sides,1)
       OR coalesce(r.value->>'die_sides','') !~ '^[0-9]{1,3}
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR (r.value->>'die_sides')::integer<>v_weapon_sides
       OR r.value->>'rerolled' IS DISTINCT FROM 'true'
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_CRITICAL_GWF_REROLL_INVALID';
  END IF;

  SELECT coalesce(sum(value::integer),0)
    INTO v_weapon_sum
    FROM jsonb_array_elements_text(coalesce(p_extra_weapon_dice,'[]'::jsonb)) d(value);
  SELECT coalesce(sum(value::integer),0)
    INTO v_sneak_sum
    FROM jsonb_array_elements_text(coalesce(p_extra_sneak_dice,'[]'::jsonb)) d(value);
  v_old_damage:=(p_result->>'damage_total')::integer;
  v_old_weapon_sum:=(p_result->>'damage_dice_total')::integer;
  v_old_sneak_sum:=coalesce(nullif(p_result->>'sneak_attack_dice_total','')::integer,0);

  v_result:=p_result||jsonb_build_object(
    'damage_dice',coalesce(p_result->'damage_dice','[]'::jsonb)||coalesce(p_extra_weapon_dice,'[]'::jsonb),
    'damage_dice_total',v_old_weapon_sum+v_weapon_sum,
    'sneak_attack_dice',coalesce(p_result->'sneak_attack_dice','[]'::jsonb)||coalesce(p_extra_sneak_dice,'[]'::jsonb),
    'sneak_attack_dice_total',v_old_sneak_sum+v_sneak_sum,
    'sneak_attack_dice_count',v_sneak_count*2,
    'damage_total',v_old_damage+v_weapon_sum+v_sneak_sum,
    'great_weapon_fighting_rerolls',
      coalesce(p_result->'great_weapon_fighting_rerolls','[]'::jsonb)||coalesce(p_gwf_rerolls,'[]'::jsonb),
    'fighter_protection_critical_dice_added',true,
    'fighter_protection_critical_weapon_bonus_dice',coalesce(p_extra_weapon_dice,'[]'::jsonb),
    'fighter_protection_critical_sneak_bonus_dice',coalesce(p_extra_sneak_dice,'[]'::jsonb)
  );
  RETURN v_result;
END;
$fn$;

CREATE TABLE gm_s02.fighter_protection_receipts_2014 (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  protector_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,protector_member_id,request_id),
  UNIQUE(room_id,protector_member_id,roll_receipt_id),
  UNIQUE(room_id,roll_receipt_id)
);
ALTER TABLE gm_s02.fighter_protection_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_protection_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_protection_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_protection_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_equipped_shield_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_fighter_protection_roll_2014(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_incoming_attacks_v1(
  p_code text,
  p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_protector_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_protector_token jsonb;
  v_attacker_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_candidate record;
  v_items jsonb:='[]'::jsonb;
  v_count integer;
  v_protector_x integer;
  v_protector_y integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_target_x integer;
  v_target_y integer;
  v_protector_size integer;
  v_attacker_size integer;
  v_target_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_REQUIRED';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_protector_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR SHARE;
  IF NOT FOUND OR v_protector_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_PROTECTOR_NOT_ACTIVE';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_protector_state.conditions)='array'
        THEN v_protector_state.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',
      condition.value->>'displayName',condition.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR SHARE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
       WHERE entity.value->>'actorId'=v_member::text)<>1 THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  SELECT entity.value INTO v_protector_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
   WHERE entity.value->>'actorId'=v_member::text;
  IF coalesce(v_protector_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_protector_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;
  v_protector_x:=(v_protector_token->>'x')::integer;
  v_protector_y:=(v_protector_token->>'y')::integer;
  v_protector_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_protector_state.sheet_snapshot);
  IF v_protector_size IS NULL THEN
    RETURN jsonb_build_object('status','ok','items','[]'::jsonb);
  END IF;

  FOR v_candidate IN
    SELECT
      rr.created_at,
      receipt.id AS receipt_id,
      rr.member_id AS attacker_member_id,
      coalesce(nullif(attacker.display_name,''),nullif(attacker.character->>'name',''),
        nullif(attacker_state.sheet_snapshot->>'name',''),'Saldıran') AS attacker_name,
      parsed.result->>'target_actor_id' AS target_actor_id,
      coalesce(nullif(target_player.display_name,''),nullif(target_player.character->>'name',''),
        nullif(target_state.sheet_snapshot->>'name',''),'Hedef') AS target_name,
      coalesce(nullif(parsed.result->>'weapon_name',''),'Silah saldırısı') AS weapon_name,
      (parsed.result->>'total')::integer AS total,
      (parsed.result->>'natural')::integer AS natural,
      (parsed.result->>'target_ac')::integer AS target_ac,
      parsed.result->>'mode' AS mode
    FROM gm_s02.roll_requests rr
    JOIN gm_s02.receipts receipt
      ON receipt.room_id=rr.room_id
     AND receipt.member_id=rr.member_id
     AND receipt.permit_id=rr.permit_id
     AND receipt.id=(rr.rpc_result->>'receipt_id')::uuid
    JOIN public.dnd_players attacker
      ON attacker.id=rr.member_id AND attacker.room_id=rr.room_id
    CROSS JOIN LATERAL (SELECT rr.rpc_result->'result' AS result) parsed
    JOIN gm_combat.combatant_states attacker_state
      ON attacker_state.room_id=rr.room_id
     AND attacker_state.encounter_id=v_encounter.encounter_id
     AND attacker_state.actor_id=rr.member_id::text
    JOIN gm_combat.combatant_states target_state
      ON target_state.room_id=rr.room_id
     AND target_state.encounter_id=v_encounter.encounter_id
     AND target_state.actor_id=parsed.result->>'target_actor_id'
    LEFT JOIN public.dnd_players target_player
      ON target_player.id::text=parsed.result->>'target_actor_id'
     AND target_player.room_id=v_room.id
    WHERE rr.room_id=v_room.id
      AND rr.member_id<>v_member
      AND rr.request_kind='attack'
      AND receipt.consumed_at IS NOT NULL
      AND receipt.v5_combat_applied_at IS NULL
      AND parsed.result->>'roll_kind'='weapon_attack'
      AND parsed.result->>'encounter_id'=v_encounter.encounter_id::text
      AND parsed.result->>'target_actor_id'<>v_member::text
      AND parsed.result->>'hit'='true'
      AND parsed.result->>'damage_applied'='false'
      AND parsed.result->>'mode' IN ('normal','advantage')
      AND NOT (parsed.result ? 'fighter_protection_applied')
      AND NOT (parsed.result ? 'valor_combat_inspiration_bonus')
      AND coalesce(parsed.result->>'natural','') ~ '^(2|[3-9]|1[0-9]|20)$'
      AND coalesce(parsed.result->>'total','') ~ '^-?[0-9]{1,5}$'
      AND coalesce(parsed.result->>'target_ac','') ~ '^[0-9]{1,3}$'
      AND NOT EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
              THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
          ) decision(value)
         WHERE decision.value->>'kind'='s02_roll_resolution'
           AND decision.value->>'receipt_id'=receipt.id::text
      )
    ORDER BY rr.created_at DESC
    LIMIT 40
  LOOP
    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_attacker_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.attacker_member_id::text;

    SELECT count(*) INTO v_count
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;
    IF v_count<>1 THEN CONTINUE; END IF;
    SELECT entity.value INTO v_target_token
      FROM jsonb_array_elements(v_scene.scene_json->'entities') entity(value)
     WHERE entity.value->>'actorId'=v_candidate.target_actor_id;

    IF coalesce(v_attacker_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;
    v_attacker_x:=(v_attacker_token->>'x')::integer;
    v_attacker_y:=(v_attacker_token->>'y')::integer;
    v_target_x:=(v_target_token->>'x')::integer;
    v_target_y:=(v_target_token->>'y')::integer;

    SELECT * INTO v_target_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.target_actor_id;
    SELECT * INTO v_attacker_state
      FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
       AND actor_id=v_candidate.attacker_member_id::text;

    v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_target_state.actor_type,v_target_state.sheet_snapshot
    );
    v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_attacker_state.actor_type,v_attacker_state.sheet_snapshot
    );
    IF v_target_size IS NULL OR v_attacker_size IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_attacker_state.conditions)='array'
          THEN v_attacker_state.conditions ELSE '[]'::jsonb END
      ) attacker_condition(value)
      WHERE lower(coalesce(attacker_condition.value->>'condition_id',
        attacker_condition.value->>'conditionId',attacker_condition.value->>'displayName',
        attacker_condition.value #>> '{}')) IN
        ('invisible','invisibility','görünmez','görünmezlik','gorunmez','gorunmezlik')
    ) THEN CONTINUE; END IF;

    v_gap_x:=greatest(0,
      v_protector_x-(v_target_x+v_target_size-1),
      v_target_x-(v_protector_x+v_protector_size-1));
    v_gap_y:=greatest(0,
      v_protector_y-(v_target_y+v_target_size-1),
      v_target_y-(v_protector_y+v_protector_size-1));
    v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
    IF v_distance_ft>5 THEN CONTINUE; END IF;

    v_sight:=gm_scene.line_of_sight_clear_2014(
      v_scene.scene_json,v_protector_x,v_protector_y,v_attacker_x,v_attacker_y
    );
    IF NOT coalesce(v_sight,false) THEN CONTINUE; END IF;

    v_items:=v_items||jsonb_build_array(jsonb_build_object(
      'receipt_id',v_candidate.receipt_id,
      'attacker_member_id',v_candidate.attacker_member_id,
      'attacker_name',v_candidate.attacker_name,
      'target_actor_id',v_candidate.target_actor_id,
      'target_name',v_candidate.target_name,
      'weapon_name',v_candidate.weapon_name,
      'total',v_candidate.total,
      'natural',v_candidate.natural,
      'target_ac',v_candidate.target_ac,
      'mode',v_candidate.mode,
      'distance_ft',v_distance_ft
    ));
  END LOOP;

  RETURN jsonb_build_object('status','ok','items',v_items);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_fighter_protection_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.fighter_protection_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_result jsonb;
  v_available jsonb;
  v_receipt_id uuid;
  v_log text;
  v_target_name text;
  v_old_total integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND protector_member_id=v_member
     AND request_id=p_request_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result
    );
  END IF;
  SELECT * INTO v_existing
    FROM gm_s02.fighter_protection_receipts_2014
   WHERE room_id=v_room.id AND roll_receipt_id=p_roll_receipt_id;
  IF FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ALREADY_USED_ON_ATTACK';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR NOT gm_s02.character_has_protection_fighting_style_2014(v_binding.approved_sheet)
     OR NOT gm_s02.character_has_equipped_shield_2014(v_binding.approved_sheet) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_STYLE_AND_EQUIPPED_SHIELD_REQUIRED';
  END IF;

  v_available:=public.s02_fighter_protection_incoming_attacks_v1(p_code,p_invite);
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_available->'items')='array'
        THEN v_available->'items' ELSE '[]'::jsonb END
    ) item(value)
    WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_NOT_ELIGIBLE';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND request_kind='attack'
     AND (rpc_result->>'receipt_id')=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL
     OR v_roll_receipt.v5_combat_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_MUST_BE_UNRESOLVED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_room.gm_memory->'decisions')='array'
          THEN v_room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_GM_ALREADY_RESOLVED_ATTACK';
  END IF;

  v_result:=gm_s02.resolve_fighter_protection_roll_2014(
    v_roll_request.rpc_result->'result',
    1+floor(random()*20)::integer
  );
  v_old_total:=coalesce((v_result->>'fighter_protection_previous_total')::integer,0);
  SELECT item.value->>'target_name' INTO v_target_name
    FROM jsonb_array_elements(v_available->'items') item(value)
   WHERE item.value->>'receipt_id'=p_roll_receipt_id::text
   LIMIT 1;
  v_target_name:=coalesce(v_target_name,
    nullif(v_roll_request.rpc_result->'result'->>'target_actor_id',''),'hedef');

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_ATTACK_RECEIPT_UPDATE_FAILED'; END IF;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id
     AND encounter_id=(v_result->>'encounter_id')::uuid
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_FIGHTER_PROTECTION_REACTION_RACE'; END IF;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.fighter_protection_receipts_2014(
    id,room_id,protector_member_id,request_id,roll_receipt_id,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_request_id,p_roll_receipt_id,
    jsonb_build_object(
      'status','committed','roll_receipt_id',p_roll_receipt_id,
      'attacker_member_id',v_roll_request.member_id,
      'previous_total',v_old_total,'total',v_result->>'total',
      'natural',v_result->>'natural','target_ac',v_result->>'target_ac',
      'hit',v_result->>'hit','critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'mode',v_result->>'mode',
      'distance_ft',5
    )
  );

  v_log:=format(
    'Koruma · %s hedefe yönelen saldırıya %s uyguladı · %s / AC %s · %s',
    coalesce(nullif(v_binding.approved_sheet->>'name',''),'Savaşçı'),
    CASE WHEN v_result->>'mode'='disadvantage' THEN 'dezavantaj' ELSE 'normalleştirme' END,
    v_result->>'total',v_result->>'target_ac',
    CASE WHEN v_result->>'hit'='true' THEN 'İSABET' ELSE 'ISKA' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object(
      'roll_receipt_id',p_roll_receipt_id,
      'previous_total',v_old_total,
      'total',v_result->>'total',
      'natural',v_result->>'natural',
      'target_ac',v_result->>'target_ac',
      'mode',v_result->>'mode',
      'hit',v_result->>'hit',
      'critical',v_result->>'critical',
      'damage_total',v_result->>'damage_total',
      'reaction_spent',true
    )
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_fighter_protection_incoming_attacks_v1(text,text)
  IS 'Lists unresolved, visible weapon attacks against another creature within 5 feet of the authenticated Fighter while their approved Protection style, shield and reaction are available.';
COMMENT ON FUNCTION public.s02_fighter_protection_v1(text,text,uuid,uuid)
  IS 'Applies D&D 5e 2014 Protection Fighting Style as a one-time reaction before GM combat application, updating the authoritative attack receipt idempotently.';

NOTIFY pgrst,'reload schema';
COMMIT;
