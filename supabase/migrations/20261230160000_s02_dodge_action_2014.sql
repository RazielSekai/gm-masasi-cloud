-- D&D 5e 2014 Dodge action: server-owned action cost and combatant-scoped duration.
BEGIN;

ALTER TABLE gm_combat.combatant_states
  ADD COLUMN IF NOT EXISTS dodge_active boolean NOT NULL DEFAULT false;
COMMENT ON COLUMN gm_combat.combatant_states.dodge_active IS
  'D&D 5e 2014 Dodge action remains active until this combatant next starts a turn, or the combatant becomes incapacitated / speed 0.';

CREATE TABLE IF NOT EXISTS gm_combat.dodge_action_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id)
);
ALTER TABLE gm_combat.dodge_action_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_combat.dodge_action_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.dodge_action_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

-- Dodge belongs to the combatant, not to the currently-active turn row. Refresh it
-- only when that same combatant's next turn begins; intervening actors do not clear it.
CREATE OR REPLACE FUNCTION gm_combat.clear_dodge_on_turn_start_2014()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,gm_combat
AS $fn$
BEGIN
  IF NEW.turn_id IS DISTINCT FROM OLD.turn_id THEN
    UPDATE gm_combat.combatant_states
       SET dodge_active=false,state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=NEW.room_id AND encounter_id=NEW.encounter_id
       AND actor_id=NEW.actor_id AND dodge_active=true;
  END IF;
  RETURN NEW;
END;
$fn$;
ALTER FUNCTION gm_combat.clear_dodge_on_turn_start_2014() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.clear_dodge_on_turn_start_2014()
  FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS gm_combat_clear_dodge_on_turn_start_2014 ON gm_combat.turn_economy;
CREATE TRIGGER gm_combat_clear_dodge_on_turn_start_2014
AFTER UPDATE OF turn_id ON gm_combat.turn_economy
FOR EACH ROW WHEN (OLD.turn_id IS DISTINCT FROM NEW.turn_id)
EXECUTE FUNCTION gm_combat.clear_dodge_on_turn_start_2014();

-- The PHB 2014 Dodge benefits end immediately if the dodger becomes incapacitated
-- or has speed 0. Keep that lifecycle in the authoritative combatant state.
CREATE OR REPLACE FUNCTION gm_combat.cancel_dodge_when_disabled_2014()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,gm_combat
AS $fn$
BEGIN
  IF NEW.dodge_active AND (
    NEW.hit_points<=0 OR NEW.movement_speed_ft=0 OR EXISTS (
      SELECT 1
        FROM jsonb_array_elements(coalesce(NEW.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    )
  ) THEN
    UPDATE gm_combat.combatant_states
       SET dodge_active=false,state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=NEW.room_id AND encounter_id=NEW.encounter_id
       AND actor_id=NEW.actor_id AND dodge_active=true;
  END IF;
  RETURN NEW;
END;
$fn$;
ALTER FUNCTION gm_combat.cancel_dodge_when_disabled_2014() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.cancel_dodge_when_disabled_2014()
  FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS gm_combat_cancel_dodge_when_disabled_2014 ON gm_combat.combatant_states;
CREATE TRIGGER gm_combat_cancel_dodge_when_disabled_2014
AFTER UPDATE OF hit_points,conditions,movement_speed_ft ON gm_combat.combatant_states
FOR EACH ROW WHEN (NEW.dodge_active)
EXECUTE FUNCTION gm_combat.cancel_dodge_when_disabled_2014();

CREATE OR REPLACE FUNCTION public.s02_dodge_action_v1(
  p_code text,
  p_invite text,
  p_request_id uuid,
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
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_existing gm_combat.dodge_action_receipts_2014%ROWTYPE;
  v_request_digest text;
  v_turn_revision bigint;
  v_encounter_revision bigint;
  v_event_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
  v_result jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DODGE_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_expected_encounter_revision IS NULL
     OR p_expected_encounter_revision<1 OR p_expected_turn_revision IS NULL
     OR p_expected_turn_revision<1 THEN
    RAISE EXCEPTION 'S02_DODGE_INPUT_INVALID';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DODGE_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:dodge:'||v_room.id::text||':'||p_request_id::text,0));

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_DODGE_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;

  v_request_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
    'encounter_id',v_encounter.encounter_id,
    'expected_encounter_revision',p_expected_encounter_revision,
    'expected_turn_revision',p_expected_turn_revision,
    'action','dodge'
  )::text,'UTF8')),'hex');
  SELECT * INTO v_existing FROM gm_combat.dodge_action_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>v_request_digest THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_DODGE_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_existing.result||jsonb_build_object('idempotent_replay',true);
  END IF;

  IF v_encounter.revision<>p_expected_encounter_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_DODGE_ENCOUNTER_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_turn.actor_id<>v_member::text
     OR v_turn.revision<>p_expected_turn_revision
     OR coalesce(v_encounter.initiative_state->>'current_actor_id',
          v_encounter.initiative_state->'order'->v_turn.turn_index->>'actor_id')<>v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_DODGE_NOT_CURRENT_TURN');
  END IF;
  IF v_turn.action_used THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_DODGE_ACTION_ALREADY_SPENT');
  END IF;

  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND OR v_state.actor_type<>'player' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_DODGE_PLAYER_COMBATANT_REQUIRED');
  END IF;
  IF v_state.hit_points<=0 OR v_state.movement_speed_ft<=0 OR EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_state.conditions,'[]'::jsonb)) c(value)
     WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
       IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_DODGE_INCAPACITATED_OR_SPEED_ZERO');
  END IF;
  IF v_state.dodge_active THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_DODGE_ALREADY_ACTIVE');
  END IF;

  UPDATE gm_combat.combatant_states
     SET dodge_active=true,state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;
  UPDATE gm_combat.turn_economy
     SET action_used=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   RETURNING revision INTO v_turn_revision;

  v_encounter_revision:=v_encounter.revision+1;
  UPDATE gm_combat.encounters
     SET revision=v_encounter_revision,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id;

  v_result:=jsonb_build_object(
    'status','committed','feature','dodge','action','dodge',
    'request_id',p_request_id,'actor_id',v_member,
    'action_used',true,'dodge_active',true,
    'duration','until_start_of_actor_next_turn',
    'turn_revision',v_turn_revision,'encounter_revision',v_encounter_revision,
    'idempotent_replay',false
  );
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,v_operation_id,v_command_id,v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,
    v_encounter_revision,1,'combat.dodge_action.started',v_result,'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,v_encounter.encounter_id,v_encounter.world_id,v_encounter.campaign_id,
    v_room.id,v_encounter_revision,'combat.dodge_action.started',
    jsonb_build_object('event_id',v_event_id,'encounter_id',v_encounter.encounter_id,
      'aggregate_revision',v_encounter_revision,'event_type','combat.dodge_action.started','feature',v_result),
    'pending'
  );
  INSERT INTO gm_combat.dodge_action_receipts_2014(room_id,member_id,encounter_id,request_id,request_digest,result)
  VALUES(v_room.id,v_member,v_encounter.encounter_id,p_request_id,v_request_digest,v_result);
  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_dodge_action_v1(text,text,uuid,bigint,bigint) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_dodge_action_v1(text,text,uuid,bigint,bigint)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_dodge_action_v1(text,text,uuid,bigint,bigint)
  TO authenticated;

-- Sight-aware Dodge defense. Without an active grid scene, visibility is presumed
-- unless the viewer is Blinded or the target is Invisible. With a grid scene, both
-- tokens and an unobstructed 2014 line of sight are required.
CREATE OR REPLACE FUNCTION gm_scene.combatant_can_see_actor_2014(
  p_room_id uuid,p_encounter_id uuid,p_viewer_actor_id text,p_target_actor_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_viewer gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_viewer_token jsonb;
  v_target_token jsonb;
BEGIN
  IF p_room_id IS NULL OR p_encounter_id IS NULL
     OR nullif(p_viewer_actor_id,'') IS NULL OR nullif(p_target_actor_id,'') IS NULL
     OR p_viewer_actor_id=p_target_actor_id THEN
    RETURN false;
  END IF;
  SELECT * INTO v_viewer FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_viewer_actor_id;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_target_actor_id;
  IF v_viewer.actor_id IS NULL OR v_target.actor_id IS NULL THEN RETURN false; END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_viewer.conditions,'[]'::jsonb)) c(value)
     WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='blinded'
  ) OR EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) c(value)
     WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='invisible'
  ) THEN
    RETURN false;
  END IF;

  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text THEN
    RETURN true;
  END IF;

  SELECT e.value INTO v_viewer_token
    FROM jsonb_array_elements(coalesce(v_scene.scene_json->'entities','[]'::jsonb)) e(value)
   WHERE e.value->>'actorId'=p_viewer_actor_id;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(coalesce(v_scene.scene_json->'entities','[]'::jsonb)) e(value)
   WHERE e.value->>'actorId'=p_target_actor_id;
  IF v_viewer_token IS NULL OR v_target_token IS NULL
     OR coalesce(v_viewer_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_viewer_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RETURN false;
  END IF;
  RETURN gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,
    (v_viewer_token->>'x')::integer,(v_viewer_token->>'y')::integer,
    (v_target_token->>'x')::integer,(v_target_token->>'y')::integer
  );
END;
$fn$;
ALTER FUNCTION gm_scene.combatant_can_see_actor_2014(uuid,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.combatant_can_see_actor_2014(uuid,uuid,text,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_scene.dodge_attack_disadvantage_2014(
  p_room_id uuid,p_encounter_id uuid,p_defender_actor_id text,p_attacker_actor_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat
AS $fn$
DECLARE
  v_defender gm_combat.combatant_states%ROWTYPE;
BEGIN
  SELECT * INTO v_defender FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_defender_actor_id;
  IF NOT FOUND OR NOT v_defender.dodge_active
     OR v_defender.hit_points<=0 OR v_defender.movement_speed_ft<=0
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(coalesce(v_defender.conditions,'[]'::jsonb)) c(value)
        WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
     ) THEN
    RETURN false;
  END IF;
  RETURN gm_scene.combatant_can_see_actor_2014(
    p_room_id,p_encounter_id,p_defender_actor_id,p_attacker_actor_id
  );
END;
$fn$;
ALTER FUNCTION gm_scene.dodge_attack_disadvantage_2014(uuid,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.dodge_attack_disadvantage_2014(uuid,uuid,text,text)
  FROM PUBLIC,anon,authenticated,service_role;

-- S-02 weapon attacks use the common 2014 advantage/disadvantage resolver.
DO $patch_dodge_weapon_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure
  ),E'\r','');
  v_old:=E'    v_armor_rule_disadvantage OR v_heavy_weapon_rule_disadvantage OR v_long_range_disadvantage OR v_close_hostile_disadvantage\n';
  v_new:=v_old
    ||E'      OR gm_scene.dodge_attack_disadvantage_2014(v_room.id,v_encounter.encounter_id,v_target_id,v_member::text)\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_DODGE_WEAPON_ATTACK_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_dodge_weapon_attack$;

-- Spell attacks against a dodging defender are also disadvantaged.
DO $patch_dodge_spell_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure
  ),E'\r','');
  v_old:=E'    v_mode:=gm_s02.resolve_attack_roll_mode(v_mode,v_close_hostile_disadvantage);\n'
    ||E'  END IF;\n'
    ||E'  v_target_ac:=v_target.armor_class;\n';
  v_new:=E'    v_mode:=gm_s02.resolve_attack_roll_mode(v_mode,v_close_hostile_disadvantage);\n'
    ||E'  END IF;\n'
    ||E'  v_mode:=gm_s02.resolve_attack_roll_mode(v_mode,\n'
    ||E'    gm_scene.dodge_attack_disadvantage_2014(v_room.id,v_encounter.encounter_id,v_target_id,v_member::text));\n'
    ||E'  v_target_ac:=v_target.armor_class;\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_DODGE_SPELL_ATTACK_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_dodge_spell_attack$;

-- Spell Dexterity saves gain advantage while Dodge is active.
DO $patch_dodge_spell_save$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_roll_gm_spell_save_v1(text,text,integer)'::regprocedure
  ),E'\r','');
  v_old:=E'  IF v_advantage AND v_disadvantage THEN v_advantage:=false; v_disadvantage:=false; END IF;\n';
  v_new:=E'  IF v_save_ability=''dex'' AND v_target.dodge_active\n'
    ||E'     AND v_target.hit_points>0 AND v_target.movement_speed_ft>0\n'
    ||E'     AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n'
    ||E'       WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n'
    ||E'         IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n'
    ||E'    v_advantage:=true;\n'
    ||E'  END IF;\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_DODGE_SPELL_SAVE_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_dodge_spell_save$;

-- GM-requested Dexterity saving throws also honor Dodge; ordinary DEX checks do not.
DO $patch_dodge_general_save$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_has_rage boolean;
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_roll_gm_request(text,text,text,text,integer)'::regprocedure
  ),E'\\r','');
  v_has_rage:=position(E'  v_rage_strength_advantage boolean := false;' IN v_definition)>0;

  -- The equipment-roll owner is common to both isolated CI and live production.
  v_old:=E'  v_armor_rule_disadvantage boolean := false;';
  v_new:=v_old||chr(10)||E'  v_dodge_dex_advantage boolean := false;';
  IF NOT v_has_rage THEN
    v_new:=v_new||chr(10)||E'  v_roll_mode text := ''normal'';';
  END IF;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_DODGE_GENERAL_SAVE_DECLARE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Resolve Dodge only for an actual DEX saving throw, not an ordinary check.
  v_old:=E'  v_armor_rule_disadvantage := gm_s02.character_armor_roll_disadvantage(v_character,v_ability,v_skill);';
  v_new:=v_old||chr(10)
    ||E'  IF p_request_kind=''check'' AND v_ability=''dex''';
  v_new:=v_new||chr(10)||E'     AND lower(coalesce(v_kind,'''')) IN (''kurtarma'',''saving_throw'',''saving throw'') THEN';
  v_new:=v_new||chr(10)||E'    SELECT EXISTS (';
  v_new:=v_new||chr(10)||E'      SELECT 1 FROM gm_combat.combatant_states cs';
  v_new:=v_new||chr(10)||E'      JOIN gm_combat.encounters ce ON ce.room_id=cs.room_id AND ce.encounter_id=cs.encounter_id';
  v_new:=v_new||chr(10)||E'      WHERE cs.room_id=v_room.id AND cs.actor_id=v_member::text AND ce.status=''active''';
  v_new:=v_new||chr(10)||E'        AND cs.dodge_active AND cs.hit_points>0 AND cs.movement_speed_ft>0';
  v_new:=v_new||chr(10)||E'        AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(cs.conditions,''[]''::jsonb)) c(value)';
  v_new:=v_new||chr(10)||E'          WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))';
  v_new:=v_new||chr(10)||E'            IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned''))';
  v_new:=v_new||chr(10)||E'    ) INTO v_dodge_dex_advantage;';
  v_new:=v_new||chr(10)||E'  END IF;';
  IF NOT v_has_rage THEN
    v_new:=v_new||chr(10)
      ||E'  v_roll_mode:=CASE WHEN v_dodge_dex_advantage AND v_armor_rule_disadvantage THEN ''normal''';
    v_new:=v_new||chr(10)||E'    WHEN v_dodge_dex_advantage THEN ''advantage''';
    v_new:=v_new||chr(10)||E'    WHEN v_armor_rule_disadvantage THEN ''disadvantage'' ELSE ''normal'' END;';
  END IF;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_DODGE_GENERAL_SAVE_STATE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  IF v_has_rage THEN
    -- Keep Barbarian Rage's STR-save advantage while combining Dodge's DEX-save
    -- advantage and the armor-proficiency disadvantage using the 2014 cancellation rule.
    v_old:=E'  v_roll_mode:=CASE WHEN v_rage_strength_advantage AND v_armor_rule_disadvantage THEN ''normal''';
    v_new:=E'  v_roll_mode:=CASE WHEN (v_rage_strength_advantage OR v_dodge_dex_advantage) AND v_armor_rule_disadvantage THEN ''normal''';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_DODGE_GENERAL_SAVE_RAGE_MODE_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
    v_old:=E'    WHEN v_rage_strength_advantage THEN ''advantage''';
    v_new:=E'    WHEN (v_rage_strength_advantage OR v_dodge_dex_advantage) THEN ''advantage''';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_DODGE_GENERAL_SAVE_RAGE_ADVANTAGE_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  ELSE
    -- The isolated S-02 fixture has no Rage extension; the permit must still carry
    -- a single, combined roll mode.
    v_old:=E'    CASE WHEN v_armor_rule_disadvantage THEN ''disadvantage'' ELSE ''normal'' END,';
    v_new:=E'    v_roll_mode,';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_DODGE_GENERAL_SAVE_PERMIT_MODE_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  IF v_has_rage THEN
    v_old:=E'    ''armor_rule_disadvantage'',v_armor_rule_disadvantage,';
    v_new:=v_old||chr(10)||E'    ''dodge_dex_advantage'',v_dodge_dex_advantage,';
  ELSE
    v_old:=E'    ''armor_rule_disadvantage'',v_armor_rule_disadvantage';
    v_new:=v_old||','||chr(10)||E'    ''dodge_dex_advantage'',v_dodge_dex_advantage,';
    v_new:=v_new||chr(10)||E'    ''roll_mode'',v_roll_mode';
  END IF;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_DODGE_GENERAL_SAVE_RESULT_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_dodge_general_save$;

-- The opportunity-attack owner rolls a separate melee d20 and needs the same Dodge rule.
DO $patch_dodge_opportunity_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.gm_v5_resolve_opportunity_attack_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,text)'::regprocedure
  ),E'\r','');
  v_old:=E'  v_natural integer;\n';
  v_new:=E'  v_natural integer;\n'
    ||E'  v_natural_a integer;\n'
    ||E'  v_natural_b integer;\n'
    ||E'  v_dodge_disadvantage boolean:=false;\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_DODGE_OPPORTUNITY_DECLARE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      ''ability'',v_ability,''natural'',v_natural,''attack_bonus'',v_attack_bonus,\n';
  v_new:=E'      ''ability'',v_ability,''natural'',v_natural,\n'
    ||E'      ''roll_mode'',CASE WHEN v_dodge_disadvantage THEN ''disadvantage'' ELSE ''normal'' END,\n'
    ||E'      ''dice'',CASE WHEN v_dodge_disadvantage THEN jsonb_build_array(v_natural_a,v_natural_b) ELSE jsonb_build_array(v_natural_a) END,\n'
    ||E'      ''attack_bonus'',v_attack_bonus,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_DODGE_OPPORTUNITY_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'    v_natural:=1+floor(random()*20)::integer;\n'
    ||E'    v_critical:=v_natural=20;\n';
  v_new:=E'    v_dodge_disadvantage:=gm_scene.dodge_attack_disadvantage_2014(\n'
    ||E'      p_room_id,p_encounter_id,v_target.actor_id,v_attacker.actor_id);\n'
    ||E'    v_natural_a:=1+floor(random()*20)::integer;\n'
    ||E'    IF v_dodge_disadvantage THEN\n'
    ||E'      v_natural_b:=1+floor(random()*20)::integer;\n'
    ||E'      v_natural:=least(v_natural_a,v_natural_b);\n'
    ||E'    ELSE\n'
    ||E'      v_natural:=v_natural_a;\n'
    ||E'    END IF;\n'
    ||E'    v_critical:=v_natural=20;\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_DODGE_OPPORTUNITY_ROLL_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_dodge_opportunity_attack$;

-- Read-model field: the client can display authoritative Dodge state after reconnect.
DO $patch_player_turn_state_dodge$
DECLARE
  v_definition text;
  v_old text:=E'''action_used'',v_turn.action_used,';
  v_new text:=E'''action_used'',v_turn.action_used,\n'
    ||E'    ''dodge_active'',coalesce(v_state.dodge_active,false),';
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_get_player_turn_state_v1(text,text)'::regprocedure
  ),E'\r','');
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_DODGE_TURN_STATE_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_player_turn_state_dodge$;

NOTIFY pgrst,'reload schema';
COMMIT;
