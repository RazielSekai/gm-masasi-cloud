-- D&D 5e 2014 Rogue Sneak Attack.
-- The S-02 attack receipt owns the dice; Combat Owner owns the once-per-turn spend.
BEGIN;

ALTER TABLE gm_combat.turn_economy
  ADD COLUMN IF NOT EXISTS sneak_attack_used boolean NOT NULL DEFAULT false;

-- Adjacent enemy eligibility is derived from the authoritative combat scene.
-- The attacker is explicitly excluded: the rule requires another enemy of the target.
CREATE OR REPLACE FUNCTION gm_s02.rogue_sneak_attack_adjacent_enemy_2014(
  p_room_id uuid,
  p_encounter_id uuid,
  p_attacker_actor_id text,
  p_target_actor_id text
) RETURNS boolean
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $function$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_target_token jsonb;
  v_target_token_count integer;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_target_kind text;
  v_target_size integer;
  v_target_x integer;
  v_target_y integer;
  v_width integer;
  v_height integer;
  v_candidate record;
  v_candidate_size integer;
  v_candidate_x integer;
  v_candidate_y integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_cells integer;
  v_incapacitated boolean;
BEGIN
  IF p_room_id IS NULL OR p_encounter_id IS NULL
     OR nullif(btrim(coalesce(p_attacker_actor_id,'')),'') IS NULL
     OR nullif(btrim(coalesce(p_target_actor_id,'')),'') IS NULL
     OR p_attacker_actor_id=p_target_actor_id THEN
    RETURN false;
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=p_room_id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array'
     OR coalesce(v_scene.scene_json->>'width','') !~ '^[0-9]+$'
     OR coalesce(v_scene.scene_json->>'height','') !~ '^[0-9]+$' THEN
    RETURN false;
  END IF;
  v_width:=(v_scene.scene_json->>'width')::integer;
  v_height:=(v_scene.scene_json->>'height')::integer;

  SELECT count(*) INTO v_target_token_count
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_target_actor_id;
  IF v_target_token_count<>1 THEN RETURN false; END IF;

  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_target_actor_id;
  v_target_kind:=lower(coalesce(v_target_token->>'kind',''));

  -- The current scene taxonomy distinguishes party-side tokens (pc/ally)
  -- from hostile tokens (enemy). Neutral tokens do not establish allegiance.
  IF v_target_kind NOT IN ('pc','ally','enemy')
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN false;
  END IF;

  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_target_actor_id;
  IF NOT FOUND
     OR (v_target_state.actor_type='player' AND v_target_kind<>'pc')
     OR (v_target_state.actor_type='npc' AND v_target_kind='pc') THEN
    RETURN false;
  END IF;

  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
    v_target_state.actor_type,v_target_state.sheet_snapshot
  );
  IF v_target_size IS NULL THEN RETURN false; END IF;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  IF v_target_x<0 OR v_target_y<0
     OR v_target_x+v_target_size>v_width
     OR v_target_y+v_target_size>v_height THEN
    RETURN false;
  END IF;

  FOR v_candidate IN
    SELECT c.actor_id,c.actor_type,c.conditions,c.sheet_snapshot,e.value AS token
      FROM gm_combat.combatant_states c
      CROSS JOIN LATERAL jsonb_array_elements(v_scene.scene_json->'entities') e(value)
     WHERE c.room_id=p_room_id
       AND c.encounter_id=p_encounter_id
       AND c.actor_id NOT IN (p_attacker_actor_id,p_target_actor_id)
       AND e.value->>'actorId'=c.actor_id
       AND (
         (v_target_kind='enemy' AND lower(coalesce(e.value->>'kind','')) IN ('pc','ally'))
         OR
         (v_target_kind IN ('pc','ally') AND lower(coalesce(e.value->>'kind',''))='enemy')
       )
  LOOP
    IF (v_candidate.actor_type='player' AND v_candidate.token->>'kind'<>'pc')
       OR (v_candidate.actor_type='npc' AND v_candidate.token->>'kind'='pc')
       OR coalesce(v_candidate.token->>'x','') !~ '^[0-9]+$'
       OR coalesce(v_candidate.token->>'y','') !~ '^[0-9]+$' THEN
      CONTINUE;
    END IF;

    -- These conditions all include the Incapacitated condition in 2014 rules.
    IF jsonb_typeof(v_candidate.conditions) IS DISTINCT FROM 'array' THEN
      CONTINUE;
    END IF;
    SELECT EXISTS (
      SELECT 1
        FROM jsonb_array_elements(v_candidate.conditions) condition(value)
       WHERE lower(coalesce(
         condition.value->>'condition_id',
         condition.value->>'conditionId',
         condition.value #>> '{}'
       )) IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) INTO v_incapacitated;
    IF v_incapacitated THEN CONTINUE; END IF;

    v_candidate_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_candidate.actor_type,v_candidate.sheet_snapshot
    );
    IF v_candidate_size IS NULL THEN CONTINUE; END IF;
    v_candidate_x:=(v_candidate.token->>'x')::integer;
    v_candidate_y:=(v_candidate.token->>'y')::integer;
    IF v_candidate_x<0 OR v_candidate_y<0
       OR v_candidate_x+v_candidate_size>v_width
       OR v_candidate_y+v_candidate_size>v_height THEN
      CONTINUE;
    END IF;

    v_gap_x:=greatest(
      0,
      v_target_x-(v_candidate_x+v_candidate_size-1),
      v_candidate_x-(v_target_x+v_target_size-1)
    );
    v_gap_y:=greatest(
      0,
      v_target_y-(v_candidate_y+v_candidate_size-1),
      v_candidate_y-(v_target_y+v_target_size-1)
    );
    v_distance_cells:=greatest(v_gap_x,v_gap_y);
    IF v_distance_cells*5<=5 THEN RETURN true; END IF;
  END LOOP;

  RETURN false;
END;
$function$;

ALTER FUNCTION gm_s02.rogue_sneak_attack_adjacent_enemy_2014(uuid,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.rogue_sneak_attack_adjacent_enemy_2014(uuid,uuid,text,text)
  FROM PUBLIC,anon,authenticated,service_role;

-- Patch the existing S-02 weapon roll function in-place. This deliberately
-- retains the complete weapon, ammunition, armor, grip, two-weapon and Extra Attack logic.
DO $patch$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL THEN
    RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_WEAPON_RPC_MISSING';
  END IF;

  v_definition:=pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure);

  v_old:=E'  v_ammunition_required boolean := false;';
  v_new:=v_old||E'\n  v_sneak_attack_used boolean;\n  v_sneak_attack_eligible boolean:=false;\n  v_sneak_attack_applied boolean:=false;\n  v_sneak_attack_dice_count integer:=0;\n  v_sneak_attack_sum integer:=0;\n  v_sneak_attack_dice jsonb:=''[]''::jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'       attack_action_attacks_remaining,attack_action_attacks_total,attack_action_loading_weapon_ids,attack_action_weapon_instance_ids\n';
  v_new:=E'       attack_action_attacks_remaining,attack_action_attacks_total,attack_action_loading_weapon_ids,attack_action_weapon_instance_ids,sneak_attack_used\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_TURN_SELECT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'       v_turn_attack_action_attacks_remaining,v_turn_attack_action_attacks_total,\n       v_turn_attack_action_loading_weapon_ids,v_turn_attack_action_weapon_instance_ids\n';
  v_new:=E'       v_turn_attack_action_attacks_remaining,v_turn_attack_action_attacks_total,\n       v_turn_attack_action_loading_weapon_ids,v_turn_attack_action_weapon_instance_ids,v_sneak_attack_used\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_TURN_INTO_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF v_action_used IS NULL OR v_bonus_action_used IS NULL OR v_turn_two_weapon_attack_eligible IS NULL THEN';
  v_new:=E'  IF v_action_used IS NULL OR v_bonus_action_used IS NULL OR v_turn_two_weapon_attack_eligible IS NULL OR v_sneak_attack_used IS NULL THEN';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_TURN_VALIDATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  END IF;\n\n  v_action_id:=gen_random_uuid();\n  v_permit_id:=gen_random_uuid();';
  v_new:=E'  END IF;\n\n'
    ||E'  -- Rogue Sneak Attack: finesse or ranged weapon, a hit, and no effective disadvantage.\n'
    ||E'  -- The alternative to advantage is another non-incapacitated enemy of the target within 5 ft.\n'
    ||E'  IF v_hit AND NOT v_sneak_attack_used\n'
    ||E'     AND lower(coalesce(v_sheet->>''class'','''')) IN (''rogue'',''haydut'',''düzenbaz'')\n'
    ||E'     AND v_level>=1 AND (v_finesse OR v_ranged) AND v_mode<>''disadvantage'' THEN\n'
    ||E'    v_sneak_attack_eligible:=v_mode=''advantage'' OR\n'
    ||E'      gm_s02.rogue_sneak_attack_adjacent_enemy_2014(\n'
    ||E'        v_room.id,v_encounter.encounter_id,v_member::text,v_target_id\n'
    ||E'      );\n'
    ||E'  END IF;\n'
    ||E'  IF v_sneak_attack_eligible THEN\n'
    ||E'    v_sneak_attack_applied:=true;\n'
    ||E'    v_sneak_attack_dice_count:=ceil(v_level::numeric/2)::integer\n'
    ||E'      * CASE WHEN v_critical THEN 2 ELSE 1 END;\n'
    ||E'    FOR v_ordinality IN 1..v_sneak_attack_dice_count LOOP\n'
    ||E'      v_natural_a:=1+floor(random()*6)::integer;\n'
    ||E'      v_sneak_attack_sum:=v_sneak_attack_sum+v_natural_a;\n'
    ||E'      v_sneak_attack_dice:=v_sneak_attack_dice||jsonb_build_array(v_natural_a);\n'
    ||E'    END LOOP;\n'
    ||E'    v_damage_total:=v_damage_total+v_sneak_attack_sum;\n'
    ||E'  END IF;\n\n'
    ||E'  v_action_id:=gen_random_uuid();\n  v_permit_id:=gen_random_uuid();';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_DAMAGE_ROLL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      ''damage_total'',v_damage_total,''damage_applied'',false,';
  v_new:=E'      ''damage_total'',v_damage_total,''damage_applied'',false,\n'
    ||E'      ''sneak_attack_eligible'',v_sneak_attack_eligible,\n'
    ||E'      ''sneak_attack_applied'',v_sneak_attack_applied,\n'
    ||E'      ''sneak_attack_dice'',v_sneak_attack_dice,\n'
    ||E'      ''sneak_attack_dice_total'',v_sneak_attack_sum,\n'
    ||E'      ''sneak_attack_dice_count'',v_sneak_attack_dice_count,\n'
    ||E'      ''sneak_attack_base_dice_count'',CASE WHEN v_sneak_attack_applied THEN ceil(v_level::numeric/2)::integer ELSE 0 END,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_RECEIPT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  );\n  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)\n';
  v_new:=E'  );\n'
    ||E'  IF v_sneak_attack_applied THEN\n'
    ||E'    v_message_text:=v_message_text||format('' · Gizli Saldırı [%s] = %s'',\n'
    ||E'      array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_sneak_attack_dice)), '', ''),\n'
    ||E'      v_sneak_attack_sum);\n'
    ||E'  END IF;\n'
    ||E'  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_MESSAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch$;

-- Combat Owner revalidates and consumes the once-per-turn marker under the
-- same encounter/turn lock, only after the hit and damage transaction succeeds.
DO $patch$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_COMBAT_OWNER_RPC_MISSING';
  END IF;
  v_definition:=pg_get_functiondef('public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure);

  v_old:=E'  v_ammunition_consumed jsonb;\nBEGIN';
  v_new:=E'  v_ammunition_consumed jsonb;\n  v_sneak_attack_used boolean;\nBEGIN';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_OWNER_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_magical:=coalesce((v_attack->>''damage_magical'')::boolean,false);\n\n  -- Zero damage records a resolved miss without changing HP. A hit uses the';
  v_new:=E'  v_magical:=coalesce((v_attack->>''damage_magical'')::boolean,false);\n\n'
    ||E'  IF coalesce((v_attack->>''sneak_attack_applied'')::boolean,false) THEN\n'
    ||E'    IF NOT v_hit OR coalesce((v_attack->>''sneak_attack_dice_total'')::integer,0)<=0\n'
    ||E'       OR coalesce((v_attack->>''sneak_attack_dice_count'')::integer,0)<=0\n'
    ||E'       OR jsonb_typeof(v_attack->''sneak_attack_dice'') IS DISTINCT FROM ''array''\n'
    ||E'       OR jsonb_array_length(v_attack->''sneak_attack_dice'')<>(v_attack->>''sneak_attack_dice_count'')::integer THEN\n'
    ||E'      RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''V5_S02_SNEAK_ATTACK_RECEIPT_INVALID'');\n'
    ||E'    END IF;\n'
    ||E'    SELECT sneak_attack_used INTO v_sneak_attack_used\n'
    ||E'      FROM gm_combat.turn_economy\n'
    ||E'     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text\n'
    ||E'     FOR UPDATE;\n'
    ||E'    IF NOT FOUND OR v_sneak_attack_used IS DISTINCT FROM false THEN\n'
    ||E'      RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_S02_SNEAK_ATTACK_ALREADY_USED_THIS_TURN'');\n'
    ||E'    END IF;\n'
    ||E'  END IF;\n\n'
    ||E'  -- Zero damage records a resolved miss without changing HP. A hit uses the';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_OWNER_LOCK_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF v_result->>''status''=''duplicate'' THEN RETURN v_result; END IF;\n  v_ammunition_instance_id:=nullif(v_attack->>''ammunition_instance_id'','''');';
  v_new:=E'  IF v_result->>''status''=''duplicate'' THEN RETURN v_result; END IF;\n'
    ||E'  IF coalesce((v_attack->>''sneak_attack_applied'')::boolean,false) THEN\n'
    ||E'    UPDATE gm_combat.turn_economy\n'
    ||E'       SET sneak_attack_used=true,revision=revision+1,updated_at=clock_timestamp()\n'
    ||E'     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n'
    ||E'       AND actor_id=p_member_id::text AND sneak_attack_used=false;\n'
    ||E'    IF NOT FOUND THEN RAISE EXCEPTION ''V5_S02_SNEAK_ATTACK_ATOMIC_SPEND_FAILED''; END IF;\n'
    ||E'    v_result:=v_result||jsonb_build_object(''sneak_attack_spent'',true);\n'
    ||E'  END IF;\n'
    ||E'  v_ammunition_instance_id:=nullif(v_attack->>''ammunition_instance_id'','''');';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_OWNER_SPEND_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch$;

-- A new turn restores the once-per-turn feature without resting or a daily resource.
DO $patch$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.gm_v5_advance_turn_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text)') IS NULL THEN
    RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_ADVANCE_TURN_RPC_MISSING';
  END IF;
  v_definition:=pg_get_functiondef('public.gm_v5_advance_turn_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text)'::regprocedure);
  v_old:=E'         two_weapon_attack_eligible=false,attack_action_weapon_instance_id=NULL,\n';
  v_new:=E'         two_weapon_attack_eligible=false,sneak_attack_used=false,attack_action_weapon_instance_id=NULL,\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'ROGUE_SNEAK_ATTACK_TURN_RESET_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch$;

NOTIFY pgrst,'reload schema';
COMMIT;
