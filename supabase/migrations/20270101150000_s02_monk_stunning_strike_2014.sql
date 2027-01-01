-- D&D 5e 2014 Monk Stunning Strike: signed melee-hit receipt, one Ki per strike,
-- server-side Constitution save, Combat Owner condition and end-of-next-turn expiry.
BEGIN;

CREATE TABLE IF NOT EXISTS gm_s02.monk_stunning_strike_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  attack_receipt_id uuid NOT NULL,
  strike_index smallint NOT NULL CHECK (strike_index BETWEEN -1 AND 1),
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id),
  UNIQUE(room_id,member_id,attack_receipt_id,strike_index)
);
ALTER TABLE gm_s02.monk_stunning_strike_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.monk_stunning_strike_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.monk_stunning_strike_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

-- Store the authoritative S-02 turn ID and weapon classification in every
-- player weapon-attack receipt. Flurry already stores its turn ID separately.
DO $patch_monk_stunning_weapon_receipt$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  SELECT pg_get_functiondef(
    'public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure
  ) INTO v_definition;

  v_old:=E'  v_sneak_attack_used boolean;';
  v_new:=v_old||E'\n  v_turn_id uuid;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_WEAPON_TURN_VARIABLE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      attack_action_attacks_remaining,attack_action_attacks_total,attack_action_loading_weapon_ids,attack_action_weapon_instance_ids,sneak_attack_used\n    FROM gm_combat.turn_economy\n    WHERE encounter_id=$1 AND room_id=$2 AND actor_id=$3 FOR UPDATE' ;
  v_new:=E'      attack_action_attacks_remaining,attack_action_attacks_total,attack_action_loading_weapon_ids,attack_action_weapon_instance_ids,sneak_attack_used,turn_id\n    FROM gm_combat.turn_economy\n    WHERE encounter_id=$1 AND room_id=$2 AND actor_id=$3 FOR UPDATE';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_WEAPON_TURN_SELECT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      v_turn_attack_action_attacks_remaining,v_turn_attack_action_attacks_total,\n      v_turn_attack_action_loading_weapon_ids,v_turn_attack_action_weapon_instance_ids,v_sneak_attack_used\n    USING v_encounter.encounter_id,v_room.id,v_member::text;';
  v_new:=E'      v_turn_attack_action_attacks_remaining,v_turn_attack_action_attacks_total,\n      v_turn_attack_action_loading_weapon_ids,v_turn_attack_action_weapon_instance_ids,v_sneak_attack_used,v_turn_id\n    USING v_encounter.encounter_id,v_room.id,v_member::text;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_WEAPON_TURN_INTO_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT FOUND OR v_attacker.actor_type<>''player'' THEN\n    RAISE EXCEPTION ''S02_ATTACK_ACTOR_NOT_IN_ENCOUNTER'';\n  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (\n    SELECT 1 FROM jsonb_array_elements(coalesce(v_attacker.conditions,''[]''::jsonb)) c(value)\n     WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n       IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')\n  ) THEN RAISE EXCEPTION ''S02_ATTACK_ACTOR_CANNOT_ACT''; END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_WEAPON_ACTOR_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_reckless_attack_incoming:=\n    coalesce((v_target.resource_snapshot #>> ''{barbarian_reckless_attack,active}'')::boolean,false);\n  IF v_reckless_attack_outgoing OR v_reckless_attack_incoming THEN\n    v_mode:=gm_s02.reckless_attack_roll_mode_2014(v_mode,true);\n  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (\n    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n     WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))=''stunned''\n  ) THEN v_mode:=gm_s02.resolve_attack_roll_mode(v_mode,true); END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_WEAPON_ADVANTAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      ''attack_distance_ft'',v_target_distance_ft\n    ),true);';
  v_new:=E'      ''attack_distance_ft'',v_target_distance_ft,\n      ''melee_weapon_attack'',(NOT v_ranged AND NOT v_thrown_attack),\n      ''turn_id'',v_turn_id\n    ),true);';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_WEAPON_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_monk_stunning_weapon_receipt$;

-- A Stunned target grants advantage on player weapon and spell attack rolls.
-- A Stunned attacker cannot start a player weapon/spell attack.
DO $patch_monk_stunning_player_attacks$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  SELECT pg_get_functiondef(
    'public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure
  ) INTO v_definition;

  v_old:=E'  IF NOT FOUND OR v_attacker.actor_type<>''player'' THEN\n    RAISE EXCEPTION ''S02_SPELL_ATTACK_ACTOR_NOT_IN_ENCOUNTER'';\n  END IF;';
  IF position(v_old IN v_definition)>0 THEN
    v_new:=v_old||E'\n  IF EXISTS (\n    SELECT 1 FROM jsonb_array_elements(coalesce(v_attacker.conditions,''[]''::jsonb)) c(value)\n     WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n       IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')\n  ) THEN RAISE EXCEPTION ''S02_SPELL_ATTACK_ACTOR_CANNOT_ACT''; END IF;';
    v_definition:=replace(v_definition,v_old,v_new);
  ELSE
    v_old:=E'  IF NOT FOUND OR v_attacker.actor_type<>''player'' THEN\n    RAISE EXCEPTION ''S02_SPELL_ATTACK_ACTOR_NOT_IN_ENCOUNTER'';\n  END IF;';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_MONK_STUNNING_SPELL_ACTOR_ANCHOR_MISSING';
    END IF;
    v_new:=v_old||E'\n  IF EXISTS (\n    SELECT 1 FROM jsonb_array_elements(coalesce(v_attacker.conditions,''[]''::jsonb)) c(value)\n     WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n       IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')\n  ) THEN RAISE EXCEPTION ''S02_SPELL_ATTACK_ACTOR_CANNOT_ACT''; END IF;';
  END IF;

  v_old:=E'  v_reckless_attack_incoming:=\n    coalesce((v_target.resource_snapshot #>> ''{barbarian_reckless_attack,active}'')::boolean,false);\n  IF v_reckless_attack_incoming THEN\n    v_mode:=gm_s02.reckless_attack_roll_mode_2014(v_mode,true);\n  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (\n    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n     WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))=''stunned''\n  ) THEN v_mode:=gm_s02.resolve_attack_roll_mode(v_mode,true); END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_SPELL_ADVANTAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_monk_stunning_player_attacks$;

-- Opportunity attacks against a Stunned target also have advantage. The
-- existing resolver already suppresses an OA by a Stunned attacker.
DO $patch_monk_stunning_opportunity_attacks$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  SELECT pg_get_functiondef(
    'public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)'::regprocedure
  ) INTO v_definition;
  v_old:=E'    v_roll_mode:=gm_s02.reckless_attack_roll_mode_2014(\n      CASE WHEN v_dodge_disadvantage THEN ''disadvantage'' ELSE ''normal'' END,\n      v_reckless_attack_incoming);';
  v_new:=v_old||E'\n    IF EXISTS (\n      SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n       WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))=''stunned''\n    ) THEN v_roll_mode:=gm_s02.resolve_attack_roll_mode(v_roll_mode,true); END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_OA_ADVANTAGE_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_monk_stunning_opportunity_attacks$;

-- Preserve the Monk/turn provenance on the condition entry so the turn-owner
-- trigger can expire it exactly when that Monk finishes their next turn.
DO $patch_monk_stunning_condition_metadata$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  SELECT pg_get_functiondef(
    'public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
  ) INTO v_definition;
  v_old:=E'          v_conditions:=v_conditions||jsonb_build_array(jsonb_build_object(\n            ''id'',p_operation_id::text||'':''||(v_seq+1)::text,\n            ''condition_id'',v_condition,''applied_by'',''gm-v5-combat-owner'',\n            ''applied_at_round'',coalesce((v_encounter.initiative_state->>''round'')::integer,1)\n          ));';
  v_new:=E'          v_conditions:=v_conditions||jsonb_build_array(\n            jsonb_build_object(\n              ''id'',p_operation_id::text||'':''||(v_seq+1)::text,\n              ''condition_id'',v_condition,\n              ''applied_by'',coalesce(v_effect->>''applied_by'',''gm-v5-combat-owner''),\n              ''applied_at_round'',coalesce((v_encounter.initiative_state->>''round'')::integer,1)\n            ) || jsonb_strip_nulls(jsonb_build_object(\n              ''stun_source_actor_id'',v_effect->>''stun_source_actor_id'',\n              ''stun_source_turn_id'',v_effect->>''stun_source_turn_id''\n            ))\n          );';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_CONDITION_METADATA_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Each successful Stunning Strike is a distinct source instance. Do not
  -- collapse multiple hits in one Monk turn into an existing Stunned entry.
  v_old:=E'        ELSIF NOT EXISTS (\n          SELECT 1 FROM jsonb_array_elements(v_conditions) c(value)\n           WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))=v_condition\n        ) THEN';
  v_new:=E'        ELSIF (v_condition=''stunned'' AND v_effect->>''applied_by''=''monk-stunning-strike-2014'')\n           OR NOT EXISTS (\n          SELECT 1 FROM jsonb_array_elements(v_conditions) c(value)\n           WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))=v_condition\n        ) THEN';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_CONDITION_REPEAT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_monk_stunning_condition_metadata$;

CREATE OR REPLACE FUNCTION gm_combat.expire_monk_stunning_strike_on_source_turn_end_2014()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $function$
DECLARE
  v_target gm_combat.combatant_states%ROWTYPE;
  v_conditions jsonb;
  v_character jsonb;
  v_skill_ranks jsonb;
  v_previous_write_flag text;
BEGIN
  IF NEW.turn_id IS NOT DISTINCT FROM OLD.turn_id OR OLD.actor_id IS NULL THEN
    RETURN NEW;
  END IF;

  FOR v_target IN
    SELECT *
      FROM gm_combat.combatant_states s
     WHERE s.room_id=OLD.room_id AND s.encounter_id=OLD.encounter_id
       AND EXISTS (
         SELECT 1
           FROM jsonb_array_elements(coalesce(s.conditions,'[]'::jsonb)) c(value)
          WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='stunned'
            AND c.value->>'applied_by'='monk-stunning-strike-2014'
            AND c.value->>'stun_source_actor_id'=OLD.actor_id
            AND c.value->>'stun_source_turn_id' IS DISTINCT FROM OLD.turn_id::text
       )
     FOR UPDATE
  LOOP
    SELECT coalesce(jsonb_agg(c.value ORDER BY c.ordinality),'[]'::jsonb)
      INTO v_conditions
      FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb))
           WITH ORDINALITY c(value,ordinality)
     WHERE NOT (
       lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='stunned'
       AND c.value->>'applied_by'='monk-stunning-strike-2014'
       AND c.value->>'stun_source_actor_id'=OLD.actor_id
       AND c.value->>'stun_source_turn_id' IS DISTINCT FROM OLD.turn_id::text
     );

    UPDATE gm_combat.combatant_states
       SET conditions=v_conditions,state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=OLD.room_id AND encounter_id=OLD.encounter_id
       AND actor_id=v_target.actor_id
     RETURNING * INTO v_target;

    IF v_target.actor_type='player' THEN
      SELECT character INTO v_character
        FROM public.dnd_players
       WHERE id=v_target.actor_id::uuid AND room_id=OLD.room_id AND role='player'
       FOR UPDATE;
      IF v_character IS NOT NULL THEN
        v_previous_write_flag:=current_setting('gm_combat.hp_write_authorized',true);
        PERFORM set_config('gm_combat.hp_write_authorized','on',true);
        v_character:=jsonb_set(coalesce(v_character,'{}'::jsonb),'{conditions}',v_conditions,true);
        UPDATE public.dnd_players
           SET character=v_character
         WHERE id=v_target.actor_id::uuid AND room_id=OLD.room_id AND role='player';
        PERFORM set_config('gm_combat.hp_write_authorized',coalesce(nullif(v_previous_write_flag,''),'off'),true);

        v_skill_ranks:=coalesce(v_target.sheet_snapshot->'s02SkillRanks','{}'::jsonb);
        UPDATE gm_s02.bindings
           SET approved_sheet=v_character||jsonb_build_object('s02SkillRanks',v_skill_ranks)
         WHERE room_id=OLD.room_id AND member_id=v_target.actor_id::uuid;
        IF FOUND THEN
          UPDATE gm_combat.combatant_states
             SET source_revision=(SELECT revision FROM gm_s02.bindings
                                   WHERE room_id=OLD.room_id AND member_id=v_target.actor_id::uuid),
                 sheet_snapshot=(SELECT approved_sheet FROM gm_s02.bindings
                                   WHERE room_id=OLD.room_id AND member_id=v_target.actor_id::uuid)
           WHERE room_id=OLD.room_id AND encounter_id=OLD.encounter_id
             AND actor_id=v_target.actor_id;
        END IF;
      END IF;
    END IF;
  END LOOP;
  RETURN NEW;
END;
$function$;

ALTER FUNCTION gm_combat.expire_monk_stunning_strike_on_source_turn_end_2014() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.expire_monk_stunning_strike_on_source_turn_end_2014()
  FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS gm_combat_expire_monk_stunning_2014
  ON gm_combat.turn_economy;
CREATE TRIGGER gm_combat_expire_monk_stunning_2014
BEFORE UPDATE OF turn_id ON gm_combat.turn_economy
FOR EACH ROW
EXECUTE FUNCTION gm_combat.expire_monk_stunning_strike_on_source_turn_end_2014();

CREATE OR REPLACE FUNCTION public.s02_monk_stunning_strike_v1(
  p_code text,
  p_invite text,
  p_request_id uuid,
  p_attack_receipt_id uuid,
  p_strike_index integer,
  p_expected_encounter_revision bigint,
  p_expected_turn_revision bigint
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_attack_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.monk_stunning_strike_receipts_2014%ROWTYPE;
  v_attack jsonb;
  v_strike jsonb;
  v_target_id text;
  v_level integer;
  v_prof integer;
  v_wis integer;
  v_wis_mod integer;
  v_save_dc integer;
  v_con integer;
  v_con_mod integer;
  v_target_level integer;
  v_save_source jsonb;
  v_save_bonus integer;
  v_natural integer;
  v_save_total integer;
  v_save_success boolean;
  v_ki_remaining integer;
  v_new_ki_state jsonb;
  v_character jsonb;
  v_binding_sheet jsonb;
  v_encounter_revision bigint;
  v_combat_result jsonb;
  v_effects jsonb;
  v_stunned boolean:=false;
  v_result jsonb;
  v_request_digest text;
  v_event_id uuid:=gen_random_uuid();
  v_event_sequence integer;
  v_command_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_owner_request_id uuid:=gen_random_uuid();
  v_key text;
  v_digest text;
  v_old_role text;
  v_now timestamptz:=clock_timestamp();
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_attack_receipt_id IS NULL
     OR p_strike_index NOT BETWEEN -1 AND 1
     OR p_expected_encounter_revision IS NULL OR p_expected_encounter_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_INPUT_INVALID';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:monk-stunning-strike:'||v_room.id::text||':'||p_request_id::text,0));

  v_request_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
    'feature','monk_stunning_strike_2014',
    'attack_receipt_id',p_attack_receipt_id,
    'strike_index',p_strike_index,
    'expected_encounter_revision',p_expected_encounter_revision,
    'expected_turn_revision',p_expected_turn_revision
  )::text,'UTF8')),'hex');

  SELECT * INTO v_existing
    FROM gm_s02.monk_stunning_strike_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>v_request_digest THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_MONK_STUNNING_STRIKE_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_existing.result||jsonb_build_object('idempotent_replay',true);
  END IF;

  IF EXISTS (
    SELECT 1 FROM gm_s02.monk_stunning_strike_receipts_2014
     WHERE room_id=v_room.id AND member_id=v_member
       AND attack_receipt_id=p_attack_receipt_id AND strike_index=p_strike_index
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STUNNING_STRIKE_ALREADY_ATTEMPTED');
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR UPDATE;
  IF NOT FOUND OR coalesce(v_encounter.initiative_state->>'status','')<>'active' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STUNNING_STRIKE_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;
  IF v_encounter.revision<>p_expected_encounter_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_MONK_STUNNING_STRIKE_ENCOUNTER_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STUNNING_STRIKE_APPROVED_SHEET_REQUIRED');
  END IF;
  IF translate(lower(btrim(coalesce(v_binding.approved_sheet->>'class',''))),'çğıöşü','cgiosu')
       NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STUNNING_STRIKE_MONK_REQUIRED');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 5 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STUNNING_STRIKE_LEVEL_TOO_LOW');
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
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STUNNING_STRIKE_NOT_CURRENT_TURN');
  END IF;

  SELECT * INTO v_attacker
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR v_attacker.actor_type<>'player'
     OR v_attacker.source_revision IS DISTINCT FROM v_binding.revision
     OR v_attacker.hit_points<=0
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(coalesce(v_attacker.conditions,'[]'::jsonb)) c(value)
        WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
     ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STUNNING_STRIKE_ACTOR_CANNOT_ACT');
  END IF;

  SELECT * INTO v_attack_receipt
    FROM gm_s02.receipts
   WHERE id=p_attack_receipt_id AND room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_attack_receipt.consumed_at IS NULL
     OR v_attack_receipt.expires_at<=v_now
     OR v_attack_receipt.v5_combat_applied_at IS NULL
     OR v_attack_receipt.v5_combat_apply_result->>'status' NOT IN ('committed','duplicate')
     OR v_attack_receipt.result->>'roll_kind'<>'weapon_attack'
     OR v_attack_receipt.result->>'encounter_id' IS DISTINCT FROM v_encounter.encounter_id::text
     OR v_attack_receipt.result->>'turn_id' IS DISTINCT FROM v_turn.turn_id::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STUNNING_STRIKE_ATTACK_RECEIPT_INVALID');
  END IF;

  v_attack:=v_attack_receipt.result;
  IF coalesce(v_attack->>'monk_flurry','false')='true' THEN
    IF p_strike_index NOT BETWEEN 0 AND 1
       OR jsonb_typeof(v_attack->'monk_flurry_attacks') IS DISTINCT FROM 'array'
       OR jsonb_array_length(v_attack->'monk_flurry_attacks')<>2 THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STUNNING_STRIKE_FLURRY_STRIKE_INVALID');
    END IF;
    v_strike:=v_attack->'monk_flurry_attacks'->p_strike_index;
    IF coalesce(v_strike->>'hit','')<>'true' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STUNNING_STRIKE_REQUIRES_HIT');
    END IF;
  ELSE
    IF p_strike_index<>-1 THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STUNNING_STRIKE_STRIKE_INDEX_INVALID');
    END IF;
    IF coalesce(v_attack->>'hit','')<>'true' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STUNNING_STRIKE_REQUIRES_HIT');
    END IF;
    IF coalesce(v_attack->>'melee_weapon_attack','')<>'true' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STUNNING_STRIKE_REQUIRES_MELEE_HIT');
    END IF;
    v_strike:=v_attack;
  END IF;

  v_target_id:=nullif(v_strike->>'target_actor_id','');
  IF v_target_id IS NULL OR v_target_id=v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STUNNING_STRIKE_TARGET_INVALID');
  END IF;
  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_target_id
   FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_MONK_STUNNING_STRIKE_TARGET_CHANGED');
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STUNNING_STRIKE_NO_KI_REMAINING');
  END IF;

  v_prof:=2+floor((v_level-1)/4.0)::integer;
  v_wis:=coalesce(nullif(v_binding.approved_sheet #>> '{abilityScores,wis}','')::integer,10);
  IF v_wis NOT BETWEEN 1 AND 30 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STUNNING_STRIKE_WISDOM_INVALID');
  END IF;
  v_wis_mod:=floor((v_wis-10)/2.0)::integer;
  v_save_dc:=8+v_prof+v_wis_mod;

  v_con:=coalesce(
    nullif(v_target.ability_scores->>'con','')::integer,
    nullif(v_target.sheet_snapshot #>> '{abilityScores,con}','')::integer,
    nullif(v_target.sheet_snapshot #>> '{statBlock,abilityScores,con}','')::integer,
    10
  );
  IF v_con NOT BETWEEN 1 AND 30 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_MONK_STUNNING_STRIKE_TARGET_CONSTITUTION_INVALID');
  END IF;
  v_con_mod:=floor((v_con-10)/2.0)::integer;

  IF v_target.actor_type='player' THEN
    v_target_level:=CASE WHEN coalesce(v_target.sheet_snapshot->>'level','') ~ '^[1-9][0-9]?$'
      THEN (v_target.sheet_snapshot->>'level')::integer ELSE 1 END;
    v_save_bonus:=v_con_mod
      +CASE WHEN gm_combat.has_saving_throw_proficiency_2014(v_target.sheet_snapshot,'con')
          THEN 2+floor((v_target_level-1)/4.0)::integer ELSE 0 END
      +gm_combat.saving_throw_bonus_2014(v_target.sheet_snapshot,'con');
  ELSE
    IF v_target.sheet_snapshot ? 'savingThrowBonuses'
       OR v_target.sheet_snapshot #> '{statBlock,savingThrowBonuses}' IS NOT NULL THEN
      v_save_source:=CASE WHEN v_target.sheet_snapshot ? 'savingThrowBonuses'
        THEN v_target.sheet_snapshot ELSE v_target.sheet_snapshot->'statBlock' END;
      v_save_bonus:=gm_combat.constitution_save_bonus_2014(v_save_source);
    ELSE
      v_save_bonus:=v_con_mod;
    END IF;
  END IF;

  v_natural:=1+floor(random()*20)::integer;
  v_save_total:=v_natural+v_save_bonus;
  v_save_success:=v_save_total>=v_save_dc;
  v_ki_remaining:=v_resource.uses_remaining-1;

  IF NOT v_save_success THEN
    v_effects:=jsonb_build_array(jsonb_build_object(
      'type','condition_add',
      'target_actor_id',v_target_id,
      'source_actor_id',v_member::text,
      'condition_id','stunned',
      'applied_by','monk-stunning-strike-2014',
      'stun_source_actor_id',v_member::text,
      'stun_source_turn_id',v_turn.turn_id::text
    ));
    v_key:='monk-stunning-strike:'||p_attack_receipt_id::text||':'||p_strike_index::text;
    v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_target_id||':'||v_save_dc::text,'UTF8')),'hex');
    v_old_role:=current_setting('request.jwt.claim.role',true);
    PERFORM set_config('request.jwt.claim.role','service_role',true);
    v_combat_result:=public.gm_v5_apply_combat_effects_v1(
      v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
      v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_owner_request_id,
      v_key,v_digest,v_effects
    );
    PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
    IF v_combat_result->>'status' NOT IN ('committed','duplicate') THEN
      RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_COMBAT_OWNER_FAILED: %',v_combat_result;
    END IF;
    v_encounter_revision:=coalesce(nullif(v_combat_result->>'resulting_revision','')::bigint,v_encounter.revision+1);
    v_stunned:=coalesce((v_combat_result #>> '{receipt,effects,0,added}')::boolean,false);
  ELSE
    v_encounter_revision:=v_encounter.revision+1;
    UPDATE gm_combat.encounters
       SET revision=v_encounter_revision,updated_at=v_now
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id;
  END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=v_now
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';

  SELECT character INTO v_character
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF v_character IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_PLAYER_CHARACTER_MISSING';
  END IF;
  v_new_ki_state:=jsonb_build_object(
    'max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest'
  );
  v_character:=jsonb_set(
    v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true
  );
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_PLAYER_SYNC_FAILED'; END IF;

  v_binding_sheet:=jsonb_set(
    v_binding.approved_sheet,'{classResources}',
    coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true
  );
  UPDATE gm_s02.bindings
     SET approved_sheet=v_binding_sheet
   WHERE room_id=v_room.id AND member_id=v_member AND user_id=v_user
     AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_APPROVED_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
       jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
         'recharge','short_or_long_rest','last_spent_turn_id',v_turn.turn_id),true
     ),
     state_revision=state_revision+1,updated_at=v_now
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STUNNING_STRIKE_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  v_result:=jsonb_build_object(
    'status','committed',
    'feature_key','monk_stunning_strike',
    'feature_outcome',CASE WHEN v_save_success THEN 'saved'
      WHEN v_stunned THEN 'stunned' ELSE 'immune_or_already_present' END,
    'attack_receipt_id',p_attack_receipt_id,
    'strike_index',p_strike_index,
    'target_actor_id',v_target_id,
    'target_name',v_target.display_name,
    'save_ability','con',
    'save_dc',v_save_dc,
    'save_roll',v_natural,
    'save_bonus',v_save_bonus,
    'save_total',v_save_total,
    'save_success',v_save_success,
    'stunned',v_stunned,
    'condition_duration','until_end_of_monk_next_turn',
    'turn_id',v_turn.turn_id,
    'ki_spent',1,
    'ki_remaining',v_ki_remaining,
    'ki_maximum',v_level,
    'encounter_revision',v_encounter_revision,
    'combat_result',v_combat_result
  );

  -- The Combat Owner may already have emitted sequence 1 at this same
  -- revision (for the Stunned condition). Append this feature receipt event.
  SELECT coalesce(max(sequence_no),0)+1 INTO v_event_sequence
    FROM gm_combat.domain_events
   WHERE aggregate_id=v_encounter.encounter_id
     AND aggregate_revision=v_encounter_revision;

  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,v_operation_id,v_command_id,v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,
    v_encounter_revision,v_event_sequence,'combat.class_feature.monk_stunning_strike.applied',
    v_result,'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,v_encounter.encounter_id,v_encounter.world_id,v_encounter.campaign_id,
    v_room.id,v_encounter_revision,'combat.class_feature.monk_stunning_strike.applied',
    jsonb_build_object('event_id',v_event_id,'encounter_id',v_encounter.encounter_id,
      'aggregate_revision',v_encounter_revision,
      'event_type','combat.class_feature.monk_stunning_strike.applied','result',v_result),
    'pending'
  );

  INSERT INTO gm_s02.monk_stunning_strike_receipts_2014(
    room_id,member_id,request_id,attack_receipt_id,strike_index,request_digest,result
  ) VALUES (
    v_room.id,v_member,p_request_id,p_attack_receipt_id,p_strike_index,v_request_digest,v_result
  );
  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_monk_stunning_strike_v1(
  text,text,uuid,uuid,integer,bigint,bigint
) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_monk_stunning_strike_v1(
  text,text,uuid,uuid,integer,bigint,bigint
) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_monk_stunning_strike_v1(
  text,text,uuid,uuid,integer,bigint,bigint
) TO authenticated;


-- D&D 5e 2014 Stunned: Strength and Dexterity saving throws automatically fail.
-- General GM-requested saves use S-02 too; do not generate a hidden d20 for an auto-fail.
DO $patch_monk_stunning_generic_saving_throw$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  SELECT pg_get_functiondef(
    'public.s02_roll_gm_request(text,text,text,text,integer)'::regprocedure
  ) INTO v_definition;

  v_old:=E'  v_request_index integer;';
  v_new:=v_old||E'\n  v_stunned_auto_fail boolean:=false;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_GM_SAVE_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_armor_rule_disadvantage := gm_s02.character_armor_roll_disadvantage(v_character,v_ability,v_skill);';
  v_new:=v_old||E'\n  IF p_request_kind=''check'' AND v_kind=''kurtarma'' AND v_ability IN (''str'',''dex'') THEN\n'
    ||E'    SELECT EXISTS (\n'
    ||E'      SELECT 1 FROM gm_combat.combatant_states cs\n'
    ||E'      JOIN gm_combat.encounters ce ON ce.room_id=cs.room_id AND ce.encounter_id=cs.encounter_id\n'
    ||E'      WHERE cs.room_id=v_room.id AND cs.actor_id=v_member::text AND ce.status=''active''\n'
    ||E'        AND EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(cs.conditions,''[]''::jsonb)) c(value)\n'
    ||E'          WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))=''stunned'')\n'
    ||E'    ) INTO v_stunned_auto_fail;\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_GM_SAVE_STATE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_roll := public.s02_roll_v2(p_code, v_permit_id, v_permit_content);\n'
    ||E'  v_result := v_roll->''result'';\n'
    ||E'  v_modifier := coalesce((v_result->>''modifier'')::integer,0);\n'
    ||E'  select string_agg(value, '', '' order by ordinality)\n'
    ||E'    into v_rolls_text\n'
    ||E'    from jsonb_array_elements_text(coalesce(v_result->''dice'',''[]''::jsonb)) with ordinality as d(value,ordinality);\n'
    ||E'  v_rolls_text := coalesce(v_rolls_text,''—'');';
  v_new:=E'  IF v_stunned_auto_fail THEN\n'
    ||E'    UPDATE gm_s02.permits SET revoked_at=clock_timestamp() WHERE id=v_permit_id;\n'
    ||E'    v_modifier:=0;\n'
    ||E'    v_rolls_text:=''—'';\n'
    ||E'    v_result:=jsonb_build_object(\n'
    ||E'      ''roll_kind'',''saving_throw'',''ability'',v_ability,\n'
    ||E'      ''dice'',''[]''::jsonb,''natural'',NULL,''modifier'',0,\n'
    ||E'      ''total'',0,''auto_fail'',true\n'
    ||E'    );\n'
    ||E'    v_roll:=jsonb_build_object(''status'',''automatic_failure'',''result'',v_result);\n'
    ||E'  ELSE\n'
    ||E'    v_roll := public.s02_roll_v2(p_code, v_permit_id, v_permit_content);\n'
    ||E'    v_result := v_roll->''result'';\n'
    ||E'    v_modifier := coalesce((v_result->>''modifier'')::integer,0);\n'
    ||E'    select string_agg(value, '', '' order by ordinality)\n'
    ||E'      into v_rolls_text\n'
    ||E'      from jsonb_array_elements_text(coalesce(v_result->''dice'',''[]''::jsonb)) with ordinality as d(value,ordinality);\n'
    ||E'    v_rolls_text := coalesce(v_rolls_text,''—'');\n'
    ||E'  END IF;';
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  if p_request_kind=''initiative'' then\n'
    ||E'    v_log_text := format(''İnisiyatif · D20 [%s] %s%s = %s'',\n'
    ||E'      v_rolls_text, case when v_modifier>=0 then ''+'' else ''−'' end,\n'
    ||E'      abs(v_modifier), v_result->>''total'');\n'
    ||E'  else\n'
    ||E'    v_log_text := format(''GM zar isteği · %s %s · D20 [%s] %s%s = %s · ZN %s · %s'',\n'
    ||E'      v_ability_label, v_kind_label, v_rolls_text,\n'
    ||E'      case when v_modifier>=0 then ''+'' else ''−'' end, abs(v_modifier),\n'
    ||E'      v_result->>''total'', v_dc,\n'
    ||E'      case when (v_result->>''total'')::integer >= v_dc then ''BAŞARILI'' else ''BAŞARISIZ'' end);\n'
    ||E'  end if;';
  v_new:=E'  if v_stunned_auto_fail then\n'
    ||E'    v_log_text := format(''GM zar isteği · %s kurtarma atışı · OTOMATİK BAŞARISIZ · Sersemlemiş'',v_ability_label);\n'
    ||E'  elsif p_request_kind=''initiative'' then\n'
    ||E'    v_log_text := format(''İnisiyatif · D20 [%s] %s%s = %s'',\n'
    ||E'      v_rolls_text, case when v_modifier>=0 then ''+'' else ''−'' end,\n'
    ||E'      abs(v_modifier), v_result->>''total'');\n'
    ||E'  else\n'
    ||E'    v_log_text := format(''GM zar isteği · %s %s · D20 [%s] %s%s = %s · ZN %s · %s'',\n'
    ||E'      v_ability_label, v_kind_label, v_rolls_text,\n'
    ||E'      case when v_modifier>=0 then ''+'' else ''−'' end, abs(v_modifier),\n'
    ||E'      v_result->>''total'', v_dc,\n'
    ||E'      case when (v_result->>''total'')::integer >= v_dc then ''BAŞARILI'' else ''BAŞARISIZ'' end);\n'
    ||E'  end if;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_GM_SAVE_LOG_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_monk_stunning_generic_saving_throw$;

COMMIT;
