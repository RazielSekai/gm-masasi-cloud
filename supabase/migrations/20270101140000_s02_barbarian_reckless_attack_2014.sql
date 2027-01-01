-- D&D 5e 2014 Barbarian: Reckless Attack.
-- A Barbarian can declare this once on their turn before the first attack.
-- Strength-based melee weapon attacks gain advantage; attacks against the
-- Barbarian gain advantage until that Barbarian's next turn starts.
BEGIN;

CREATE TABLE gm_s02.barbarian_reckless_attack_receipts_2014 (
  receipt_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  user_id uuid NOT NULL,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  turn_id uuid NOT NULL,
  request_id uuid NOT NULL,
  encounter_revision bigint NOT NULL CHECK (encounter_revision>=1),
  turn_revision bigint NOT NULL CHECK (turn_revision>=1),
  sheet_revision bigint NOT NULL CHECK (sheet_revision>=0),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT barbarian_reckless_attack_one_request_uq
    UNIQUE(room_id,member_id,request_id),
  CONSTRAINT barbarian_reckless_attack_once_per_turn_uq
    UNIQUE(room_id,member_id,encounter_id,turn_id)
);
ALTER TABLE gm_s02.barbarian_reckless_attack_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.barbarian_reckless_attack_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.barbarian_reckless_attack_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.reckless_attack_roll_mode_2014(
  p_mode text,p_grants_advantage boolean
) RETURNS text
LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
BEGIN
  IF p_mode NOT IN ('normal','advantage','disadvantage') THEN
    RAISE EXCEPTION 'S02_RECKLESS_ATTACK_ROLL_MODE_INVALID';
  END IF;
  IF NOT coalesce(p_grants_advantage,false) THEN
    RETURN p_mode;
  END IF;
  IF p_mode='disadvantage' THEN
    RETURN 'normal';
  END IF;
  RETURN 'advantage';
END;
$fn$;
ALTER FUNCTION gm_s02.reckless_attack_roll_mode_2014(text,boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.reckless_attack_roll_mode_2014(text,boolean)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_barbarian_reckless_attack_v1(
  p_code text,
  p_invite text,
  p_request_id uuid,
  p_expected_encounter_revision bigint,
  p_expected_turn_revision bigint
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_existing gm_s02.barbarian_reckless_attack_receipts_2014%ROWTYPE;
  v_class text;
  v_level integer;
  v_reckless_state jsonb;
  v_result jsonb;
  v_new_turn_revision bigint;
  v_now timestamptz:=clock_timestamp();
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RECKLESS_ATTACK_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_expected_encounter_revision IS NULL
     OR p_expected_encounter_revision<1 OR p_expected_turn_revision IS NULL
     OR p_expected_turn_revision<1 THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RECKLESS_ATTACK_INPUT_INVALID';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RECKLESS_ATTACK_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:barbarian-reckless:'||v_room.id::text||':'||p_request_id::text,0));

  SELECT * INTO v_existing
    FROM gm_s02.barbarian_reckless_attack_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status','duplicate','feature_key','barbarian_reckless_attack',
      'turn_id',v_existing.turn_id,'result',v_existing.result
    );
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_BARBARIAN_RECKLESS_ATTACK_APPROVED_SHEET_REQUIRED');
  END IF;

  v_class:=lower(translate(coalesce(v_binding.approved_sheet->>'class',''),
    'çğıöşü','cgiosu'));
  IF v_class NOT IN ('barbarian','barbar')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_BARBARIAN_RECKLESS_ATTACK_CLASS_REQUIRED');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 2 AND 20 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_BARBARIAN_RECKLESS_ATTACK_LEVEL_TOO_LOW');
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_BARBARIAN_RECKLESS_ATTACK_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;
  IF v_encounter.revision IS DISTINCT FROM p_expected_encounter_revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_BARBARIAN_RECKLESS_ATTACK_ENCOUNTER_REVISION_CHANGED');
  END IF;
  IF coalesce(v_encounter.initiative_state->>'current_actor_id',
       v_encounter.initiative_state->'order'
         ->greatest(coalesce(nullif(v_encounter.initiative_state->>'turn_index','')::integer,0),0)
         ->>'actor_id') IS DISTINCT FROM v_member::text THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_BARBARIAN_RECKLESS_ATTACK_NOT_CURRENT_TURN');
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   FOR UPDATE;
  IF NOT FOUND OR v_turn.actor_id IS DISTINCT FROM v_member::text
     OR v_turn.turn_id IS NULL THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_BARBARIAN_RECKLESS_ATTACK_TURN_ECONOMY_MISSING');
  END IF;
  IF v_turn.revision IS DISTINCT FROM p_expected_turn_revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_BARBARIAN_RECKLESS_ATTACK_TURN_REVISION_CHANGED');
  END IF;

  SELECT * INTO v_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR v_state.actor_type<>'player'
     OR v_state.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_BARBARIAN_RECKLESS_ATTACK_CHARACTER_REVISION_CHANGED');
  END IF;
  IF v_state.hit_points<=0 OR EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_state.conditions,'[]'::jsonb)) c(value)
     WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
       IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
  ) THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_BARBARIAN_RECKLESS_ATTACK_ACTOR_CANNOT_ACT');
  END IF;

  -- The choice must be made before the first attack of the turn. It is free:
  -- do not spend the Action, Bonus Action, Reaction, or any class resource.
  IF coalesce(cardinality(v_turn.attack_action_weapon_instance_ids),0)>0
     OR coalesce(v_turn.attack_action_attacks_remaining,0)>0 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_BARBARIAN_RECKLESS_ATTACK_FIRST_ATTACK_ALREADY_MADE');
  END IF;

  IF EXISTS (
    SELECT 1 FROM gm_s02.barbarian_reckless_attack_receipts_2014 r
     WHERE r.room_id=v_room.id AND r.member_id=v_member
       AND r.encounter_id=v_encounter.encounter_id AND r.turn_id=v_turn.turn_id
  ) THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_BARBARIAN_RECKLESS_ATTACK_ALREADY_USED');
  END IF;

  IF coalesce(v_state.resource_snapshot #>> '{barbarian_reckless_attack,active}','false')='true'
     AND v_state.resource_snapshot #>> '{barbarian_reckless_attack,turn_id}'=v_turn.turn_id::text THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_BARBARIAN_RECKLESS_ATTACK_ALREADY_USED');
  END IF;

  v_reckless_state:=jsonb_build_object(
    'active',true,'turn_id',v_turn.turn_id,
    'declared_round',v_turn.round_no,
    'declared_turn_index',v_turn.turn_index,
    'declared_at',v_now
  );
  v_result:=jsonb_build_object(
    'feature_key','barbarian_reckless_attack',
    'feature_name','Gözü Kara Saldırı',
    'class_level',v_level,
    'turn_id',v_turn.turn_id,
    'encounter_id',v_encounter.encounter_id,
    'encounter_revision',v_encounter.revision,
    'turn_revision',v_turn.revision,
    'sheet_revision',v_binding.revision,
    'declared_at',v_now,
    'cost','none',
    'outgoing_advantage','strength_melee_weapon_attacks',
    'incoming_advantage_until','start_of_next_turn'
  );

  INSERT INTO gm_s02.barbarian_reckless_attack_receipts_2014(
    room_id,member_id,user_id,encounter_id,turn_id,request_id,
    encounter_revision,turn_revision,sheet_revision,result
  ) VALUES (
    v_room.id,v_member,v_user,v_encounter.encounter_id,v_turn.turn_id,p_request_id,
    v_encounter.revision,v_turn.revision,v_binding.revision,v_result
  );

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
           coalesce(resource_snapshot,'{}'::jsonb),
           '{barbarian_reckless_attack}',v_reckless_state,true
         ),
         state_revision=state_revision+1,
         updated_at=v_now
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  UPDATE gm_combat.turn_economy
     SET revision=revision+1,updated_at=v_now
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_new_turn_revision;

  RETURN jsonb_build_object(
    'status','committed',
    'feature_key','barbarian_reckless_attack',
    'turn_id',v_turn.turn_id,
    'result',v_result,
    'resulting_turn_revision',v_new_turn_revision,
    'action_used',v_turn.action_used,
    'bonus_action_used',v_turn.bonus_action_used,
    'resource_spent',false
  );
END;
$fn$;
ALTER FUNCTION public.s02_barbarian_reckless_attack_v1(text,text,uuid,bigint,bigint) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_barbarian_reckless_attack_v1(text,text,uuid,bigint,bigint)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_barbarian_reckless_attack_v1(text,text,uuid,bigint,bigint)
  TO authenticated;

-- The benefit ends when this Barbarian's next turn begins, not when the
-- initiative passes to another combatant. The turn-economy row tracks its owner.
CREATE OR REPLACE FUNCTION gm_combat.clear_barbarian_reckless_attack_on_turn_start_2014()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,gm_combat
AS $fn$
BEGIN
  IF NEW.turn_id IS DISTINCT FROM OLD.turn_id THEN
    UPDATE gm_combat.combatant_states
       SET resource_snapshot=jsonb_set(
             coalesce(resource_snapshot,'{}'::jsonb),
             '{barbarian_reckless_attack}',
             coalesce(resource_snapshot->'barbarian_reckless_attack','{}'::jsonb)
               ||jsonb_build_object(
                 'active',false,'ended_reason','next_turn_started',
                 'ended_at',clock_timestamp()
               ),
             true
           ),
           state_revision=state_revision+1,
           updated_at=clock_timestamp()
     WHERE room_id=NEW.room_id AND encounter_id=NEW.encounter_id
       AND actor_id=NEW.actor_id
       AND resource_snapshot #>> '{barbarian_reckless_attack,active}'='true';
  END IF;
  RETURN NEW;
END;
$fn$;
ALTER FUNCTION gm_combat.clear_barbarian_reckless_attack_on_turn_start_2014() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.clear_barbarian_reckless_attack_on_turn_start_2014()
  FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS gm_combat_clear_barbarian_reckless_attack_on_turn_start_2014
  ON gm_combat.turn_economy;
CREATE TRIGGER gm_combat_clear_barbarian_reckless_attack_on_turn_start_2014
AFTER UPDATE OF turn_id ON gm_combat.turn_economy
FOR EACH ROW WHEN (OLD.turn_id IS DISTINCT FROM NEW.turn_id)
EXECUTE FUNCTION gm_combat.clear_barbarian_reckless_attack_on_turn_start_2014();

-- A Reckless Attack grants advantage only to Strength-based melee weapon
-- attack rolls. Its defensive drawback affects all attack rolls against
-- the Barbarian, including spell attacks. Advantage and disadvantage cancel.
DO $patch_reckless_weapon_attack_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure
  );

  v_old:=E'  v_dueling boolean := false;';
  v_new:=v_old||E'\n  v_reckless_attack_outgoing boolean := false;\n'
    ||E'  v_reckless_attack_incoming boolean := false;\n'
    ||E'  v_reckless_turn_id uuid;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_RECKLESS_ATTACK_WEAPON_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_natural_a:=1+floor(random()*20)::integer;';
  v_new:=E'  SELECT turn_id INTO v_reckless_turn_id\n'
    ||E'    FROM gm_combat.turn_economy\n'
    ||E'   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id\n'
    ||E'     AND actor_id=v_member::text;\n'
    ||E'  v_reckless_attack_outgoing:=\n'
    ||E'    coalesce((v_attacker.resource_snapshot #>> ''{barbarian_reckless_attack,active}'')::boolean,false)\n'
    ||E'    AND v_attacker.resource_snapshot #>> ''{barbarian_reckless_attack,turn_id}''=v_reckless_turn_id::text\n'
    ||E'    AND NOT v_ranged AND v_ability=''str'';\n'
    ||E'  v_reckless_attack_incoming:=\n'
    ||E'    coalesce((v_target.resource_snapshot #>> ''{barbarian_reckless_attack,active}'')::boolean,false);\n'
    ||E'  IF v_reckless_attack_outgoing OR v_reckless_attack_incoming THEN\n'
    ||E'    v_mode:=gm_s02.reckless_attack_roll_mode_2014(v_mode,true);\n'
    ||E'  END IF;\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_RECKLESS_ATTACK_WEAPON_ROLL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      ''mode'',v_mode,''armor_rule_disadvantage'',v_armor_rule_disadvantage,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_RECKLESS_ATTACK_WEAPON_RESULT_ANCHOR_MISSING';
  END IF;

  v_old:=E'  -- DND2014_RANGE_RESULT_V1: add compact range evidence after the base result is built.';
  v_new:=E'  v_request_result:=jsonb_set(v_request_result,''{result}'',\n'
    ||E'    (v_request_result->''result'')||jsonb_build_object(\n'
    ||E'      ''reckless_attack_advantage'',v_reckless_attack_outgoing,\n'
    ||E'      ''target_reckless_attack_advantage'',v_reckless_attack_incoming\n'
    ||E'    ),true);\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_RECKLESS_ATTACK_WEAPON_EXTENDED_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_reckless_weapon_attack_2014$;

DO $patch_reckless_spell_attack_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure
  );

  v_old:=E'  v_spell_hostile_distance_ft integer;';
  v_new:=v_old||E'\n  v_reckless_attack_incoming boolean:=false;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_RECKLESS_ATTACK_SPELL_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_natural_a:=1+floor(random()*20)::integer;';
  v_new:=E'  v_reckless_attack_incoming:=\n'
    ||E'    coalesce((v_target.resource_snapshot #>> ''{barbarian_reckless_attack,active}'')::boolean,false);\n'
    ||E'  IF v_reckless_attack_incoming THEN\n'
    ||E'    v_mode:=gm_s02.reckless_attack_roll_mode_2014(v_mode,true);\n'
    ||E'  END IF;\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_RECKLESS_ATTACK_SPELL_ROLL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      ''mode'',v_mode,''encounter_id'',v_encounter.encounter_id,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_RECKLESS_ATTACK_SPELL_RESULT_ANCHOR_MISSING';
  END IF;

  v_old:=E'  -- DND2014_RANGED_SPELL_THREAT_RESULT_V1: retain visible hostile evidence on the signed receipt.';
  v_new:=E'  v_request_result:=jsonb_set(v_request_result,''{result}'',\n'
    ||E'    (v_request_result->''result'')||jsonb_build_object(\n'
    ||E'      ''target_reckless_attack_advantage'',v_reckless_attack_incoming\n'
    ||E'    ),true);\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_RECKLESS_ATTACK_SPELL_EXTENDED_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_reckless_spell_attack_2014$;

DO $patch_reckless_opportunity_attack_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)'::regprocedure
  );

  v_old:=E'  v_dodge_disadvantage boolean:=false;';
  v_new:=v_old||E'\n  v_reckless_attack_incoming boolean:=false;\n  v_roll_mode text:=''normal'';';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_RECKLESS_ATTACK_OPPORTUNITY_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'    v_dodge_disadvantage:=gm_scene.dodge_attack_disadvantage_2014(\n'
    ||E'      p_room_id,p_encounter_id,v_target.actor_id,v_attacker.actor_id);\n'
    ||E'    v_natural_a:=1+floor(random()*20)::integer;\n'
    ||E'    IF v_dodge_disadvantage THEN\n'
    ||E'      v_natural_b:=1+floor(random()*20)::integer;\n'
    ||E'      v_natural:=least(v_natural_a,v_natural_b);\n'
    ||E'    ELSE\n'
    ||E'      v_natural:=v_natural_a;\n'
    ||E'    END IF;';
  v_new:=E'    v_dodge_disadvantage:=gm_scene.dodge_attack_disadvantage_2014(\n'
    ||E'      p_room_id,p_encounter_id,v_target.actor_id,v_attacker.actor_id);\n'
    ||E'    v_reckless_attack_incoming:=\n'
    ||E'      coalesce((v_target.resource_snapshot #>> ''{barbarian_reckless_attack,active}'')::boolean,false);\n'
    ||E'    v_roll_mode:=gm_s02.reckless_attack_roll_mode_2014(\n'
    ||E'      CASE WHEN v_dodge_disadvantage THEN ''disadvantage'' ELSE ''normal'' END,\n'
    ||E'      v_reckless_attack_incoming);\n'
    ||E'    v_natural_a:=1+floor(random()*20)::integer;\n'
    ||E'    v_natural_b:=CASE WHEN v_roll_mode=''normal'' THEN NULL\n'
    ||E'      ELSE 1+floor(random()*20)::integer END;\n'
    ||E'    v_natural:=CASE v_roll_mode\n'
    ||E'      WHEN ''advantage'' THEN greatest(v_natural_a,v_natural_b)\n'
    ||E'      WHEN ''disadvantage'' THEN least(v_natural_a,v_natural_b)\n'
    ||E'      ELSE v_natural_a END;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_RECKLESS_ATTACK_OPPORTUNITY_ROLL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      ''roll_mode'',CASE WHEN v_dodge_disadvantage THEN ''disadvantage'' ELSE ''normal'' END,\n'
    ||E'      ''dice'',CASE WHEN v_dodge_disadvantage THEN jsonb_build_array(v_natural_a,v_natural_b) ELSE jsonb_build_array(v_natural_a) END,';
  v_new:=E'      ''roll_mode'',v_roll_mode,\n'
    ||E'      ''dice'',CASE WHEN v_roll_mode=''normal'' THEN jsonb_build_array(v_natural_a)\n'
    ||E'        ELSE jsonb_build_array(v_natural_a,v_natural_b) END,\n'
    ||E'      ''target_reckless_attack_advantage'',v_reckless_attack_incoming,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_RECKLESS_ATTACK_OPPORTUNITY_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_reckless_opportunity_attack_2014$;

DO $patch_reckless_attack_player_turn_state_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_get_player_turn_state_v1(text,text)'::regprocedure
  );
  v_old:=E'    ''attack_action_attacks_total'',v_turn.attack_action_attacks_total,\n'
    ||E'    ''attack_action_attacks_remaining'',v_turn.attack_action_attacks_remaining,';
  v_new:=E'    ''attack_action_attacks_total'',v_turn.attack_action_attacks_total,\n'
    ||E'    ''attack_action_made'',(coalesce(cardinality(v_turn.attack_action_weapon_instance_ids),0)>0 OR coalesce(v_turn.attack_action_attacks_remaining,0)>0),\n'
    ||E'    ''attack_action_attacks_remaining'',v_turn.attack_action_attacks_remaining,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_RECKLESS_ATTACK_TURN_STATE_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_reckless_attack_player_turn_state_2014$;

NOTIFY pgrst,'reload schema';
COMMIT;
