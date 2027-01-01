-- D&D 5e 2014 Monk Stunning Strike: hit-bound Ki use, server CON save,
-- Combat Owner condition application and expiry at the Monk's next turn end.
BEGIN;

CREATE TABLE IF NOT EXISTS gm_s02.monk_stunning_strike_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  attack_receipt_id uuid NOT NULL,
  strike_index integer NOT NULL CHECK (strike_index BETWEEN 0 AND 2),
  request_id uuid NOT NULL,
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

-- Preserve the provenance needed to end Stunning Strike at the end of the
-- Monk's next turn. The Combat Owner remains the only writer of conditions.
DO $patch_condition_metadata$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
  );
  v_old:=E'          v_conditions:=v_conditions||jsonb_build_array(jsonb_build_object(\n'
    ||E'            ''id'',p_operation_id::text||'':''||(v_seq+1)::text,\n'
    ||E'            ''condition_id'',v_condition,''applied_by'',''gm-v5-combat-owner'',\n'
    ||E'            ''applied_at_round'',coalesce((v_encounter.initiative_state->>''round'')::integer,1)\n'
    ||E'          ));';
  v_new:=E'          v_conditions:=v_conditions||jsonb_build_array(\n'
    ||E'            jsonb_build_object(\n'
    ||E'              ''id'',p_operation_id::text||'':''||(v_seq+1)::text,\n'
    ||E'              ''condition_id'',v_condition,''applied_by'',''gm-v5-combat-owner'',\n'
    ||E'              ''applied_at_round'',coalesce((v_encounter.initiative_state->>''round'')::integer,1)\n'
    ||E'            )||jsonb_strip_nulls(jsonb_build_object(\n'
    ||E'              ''source_actor_id'',nullif(v_effect->>''source_actor_id'',''''),\n'
    ||E'              ''source_turn_id'',nullif(v_effect->>''source_turn_id'',''''),\n'
    ||E'              ''expires_at_source_turn_end'',CASE\n'
    ||E'                WHEN coalesce((v_effect->>''expires_at_source_turn_end'')::boolean,false) THEN true\n'
    ||E'                ELSE NULL END\n'
    ||E'            ))\n'
    ||E'          );';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_COMBAT_CONDITION_METADATA_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_condition_metadata$;

-- The condition expires only when the Monk finishes a later turn, not when
-- the attacker's current turn (which may be the Monk's own turn) first ends.
CREATE OR REPLACE FUNCTION gm_combat.expire_stunning_strike_on_source_turn_end_2014()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $function$
DECLARE
  v_target gm_combat.combatant_states%ROWTYPE;
  v_conditions jsonb;
  v_character jsonb;
  v_approved_sheet jsonb;
  v_skill_ranks jsonb;
  v_old_hp_write_authorized text;
BEGIN
  IF NEW.turn_id IS NOT DISTINCT FROM OLD.turn_id OR OLD.actor_id IS NULL THEN
    RETURN NEW;
  END IF;

  FOR v_target IN
    SELECT c.*
      FROM gm_combat.combatant_states c
     WHERE c.room_id=OLD.room_id AND c.encounter_id=OLD.encounter_id
       AND EXISTS (
         SELECT 1
           FROM jsonb_array_elements(coalesce(c.conditions,'[]'::jsonb)) condition(value)
          WHERE lower(coalesce(condition.value->>'condition_id',
                    condition.value->>'conditionId',condition.value #>> '{}'))='stunned'
            AND condition.value->>'source_actor_id'=OLD.actor_id
            AND condition.value->>'expires_at_source_turn_end'='true'
            AND condition.value->>'source_turn_id' IS DISTINCT FROM OLD.turn_id::text
       )
     FOR UPDATE
  LOOP
    SELECT coalesce(jsonb_agg(condition.value ORDER BY condition.ordinality),'[]'::jsonb)
      INTO v_conditions
      FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb))
           WITH ORDINALITY condition(value,ordinality)
     WHERE NOT (
       lower(coalesce(condition.value->>'condition_id',
         condition.value->>'conditionId',condition.value #>> '{}'))='stunned'
       AND condition.value->>'source_actor_id'=OLD.actor_id
       AND condition.value->>'expires_at_source_turn_end'='true'
       AND condition.value->>'source_turn_id' IS DISTINCT FROM OLD.turn_id::text
     );

    UPDATE gm_combat.combatant_states
       SET conditions=v_conditions,state_revision=state_revision+1,
           updated_at=clock_timestamp()
     WHERE room_id=OLD.room_id AND encounter_id=OLD.encounter_id
       AND actor_id=v_target.actor_id;

    IF v_target.actor_type='player' THEN
      v_old_hp_write_authorized:=current_setting('gm_combat.hp_write_authorized',true);
      PERFORM set_config('gm_combat.hp_write_authorized','on',true);
      UPDATE public.dnd_players
         SET character=jsonb_set(coalesce(character,'{}'::jsonb),'{conditions}',v_conditions,true)
       WHERE id=v_target.actor_id::uuid AND room_id=OLD.room_id AND role='player'
       RETURNING character INTO v_character;
      IF v_character IS NULL THEN
        RAISE EXCEPTION 'S02_MONK_STUNNING_CONDITION_EXPIRY_PLAYER_SYNC_FAILED';
      END IF;
      v_skill_ranks:=coalesce(v_target.sheet_snapshot->'s02SkillRanks','{}'::jsonb);
      UPDATE gm_s02.bindings
         SET approved_sheet=v_character||jsonb_build_object('s02SkillRanks',v_skill_ranks)
       WHERE room_id=OLD.room_id AND member_id=v_target.actor_id::uuid
       RETURNING approved_sheet INTO v_approved_sheet;
      IF v_approved_sheet IS NULL THEN
        RAISE EXCEPTION 'S02_MONK_STUNNING_CONDITION_EXPIRY_APPROVAL_SYNC_FAILED';
      END IF;
      UPDATE gm_combat.combatant_states
         SET source_revision=(SELECT revision FROM gm_s02.bindings
                                WHERE room_id=OLD.room_id AND member_id=v_target.actor_id::uuid),
             sheet_snapshot=v_approved_sheet
       WHERE room_id=OLD.room_id AND encounter_id=OLD.encounter_id
         AND actor_id=v_target.actor_id;
      PERFORM set_config('gm_combat.hp_write_authorized',
        coalesce(nullif(v_old_hp_write_authorized,''),'off'),true);
    END IF;
  END LOOP;

  RETURN NEW;
END;
$function$;
ALTER FUNCTION gm_combat.expire_stunning_strike_on_source_turn_end_2014() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.expire_stunning_strike_on_source_turn_end_2014()
  FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS gm_combat_expire_stunning_strike_on_source_turn_end_2014
  ON gm_combat.turn_economy;
CREATE TRIGGER gm_combat_expire_stunning_strike_on_source_turn_end_2014
AFTER UPDATE OF turn_id ON gm_combat.turn_economy
FOR EACH ROW EXECUTE FUNCTION gm_combat.expire_stunning_strike_on_source_turn_end_2014();

-- A stunned creature grants advantage to attack rolls against it. The same
-- resolver combines this with existing advantage/disadvantage cancellation.
DO $patch_weapon_attack_stunned$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure
  );
  v_old:=E'  IF NOT FOUND OR v_attacker.actor_type<>''player'' THEN\n'
    ||E'    RAISE EXCEPTION ''S02_ATTACK_ACTOR_NOT_IN_ENCOUNTER'';\n'
    ||E'  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (\n'
    ||E'    SELECT 1 FROM jsonb_array_elements(coalesce(v_attacker.conditions,''[]''::jsonb)) condition(value)\n'
    ||E'     WHERE lower(coalesce(condition.value->>''condition_id'',condition.value->>''conditionId'',condition.value #>> ''{}''))\n'
    ||E'       IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')\n'
    ||E'  ) THEN RAISE EXCEPTION ''S02_ATTACK_ACTOR_CANNOT_ACT''; END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_WEAPON_ACTOR_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  v_natural_a:=1+floor(random()*20)::integer;';
  v_new:=E'  IF EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) condition(value)\n'
    ||E'      WHERE lower(coalesce(condition.value->>''condition_id'',condition.value->>''conditionId'',condition.value #>> ''{}''))=''stunned'') THEN\n'
    ||E'    v_mode:=gm_s02.reckless_attack_roll_mode_2014(v_mode,true);\n'
    ||E'  END IF;\n'
    ||v_old;';
  v_new:=E'  IF v_reckless_attack_outgoing OR v_reckless_attack_incoming THEN\n'
    ||E'    v_mode:=gm_s02.reckless_attack_roll_mode_2014(v_mode,true);\n'
    ||E'  END IF;\n'
    ||E'  IF EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) condition(value)\n'
    ||E'      WHERE lower(coalesce(condition.value->>''condition_id'',condition.value->>''conditionId'',condition.value #>> ''{}''))=''stunned'') THEN\n'
    ||E'    v_mode:=gm_s02.reckless_attack_roll_mode_2014(v_mode,true);\n'
    ||E'  END IF;\n'
    ||E'  v_natural_a:=1+floor(random()*20)::integer;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_WEAPON_ADVANTAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at)\n';
  v_new:=E'  v_request_result:=jsonb_set(v_request_result,''{result}'',\n'
    ||E'    (v_request_result->''result'')||jsonb_build_object(\n'
    ||E'      ''melee_weapon_attack'',(NOT v_ranged AND NOT v_thrown_attack),\n'
    ||E'      ''turn_id'',(SELECT turn_id FROM gm_combat.turn_economy\n'
    ||E'        WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_member::text)\n'
    ||E'    ),true);\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_WEAPON_RECEIPT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_weapon_attack_stunned$;

DO $patch_spell_attack_stunned$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure
  );
  v_old:=E'  IF NOT FOUND OR v_attacker.actor_type<>''player'' THEN\n'
    ||E'    RAISE EXCEPTION ''S02_SPELL_ATTACK_ACTOR_NOT_IN_ENCOUNTER'';\n'
    ||E'  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (\n'
    ||E'    SELECT 1 FROM jsonb_array_elements(coalesce(v_attacker.conditions,''[]''::jsonb)) condition(value)\n'
    ||E'     WHERE lower(coalesce(condition.value->>''condition_id'',condition.value->>''conditionId'',condition.value #>> ''{}''))\n'
    ||E'       IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')\n'
    ||E'  ) THEN RAISE EXCEPTION ''S02_SPELL_ATTACK_ACTOR_CANNOT_ACT''; END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_SPELL_ACTOR_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  v_natural_a:=1+floor(random()*20)::integer;';
  v_new:=E'  IF EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) condition(value)\n'
    ||E'      WHERE lower(coalesce(condition.value->>''condition_id'',condition.value->>''conditionId'',condition.value #>> ''{}''))=''stunned'') THEN\n'
    ||E'    v_mode:=gm_s02.reckless_attack_roll_mode_2014(v_mode,true);\n'
    ||E'  END IF;\n'
    ||v_old;';
  v_new:=E'  IF v_reckless_attack_incoming THEN\n'
    ||E'    v_mode:=gm_s02.reckless_attack_roll_mode_2014(v_mode,true);\n'
    ||E'  END IF;\n'
    ||E'  IF EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) condition(value)\n'
    ||E'      WHERE lower(coalesce(condition.value->>''condition_id'',condition.value->>''conditionId'',condition.value #>> ''{}''))=''stunned'') THEN\n'
    ||E'    v_mode:=gm_s02.reckless_attack_roll_mode_2014(v_mode,true);\n'
    ||E'  END IF;\n'
    ||E'  v_natural_a:=1+floor(random()*20)::integer;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_SPELL_ADVANTAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_spell_attack_stunned$;

-- GM-requested STR/DEX saving throws follow the same 2014 stunned auto-failure.
-- Ability checks remain normal; only an actual saving-throw request is affected.
DO $patch_gm_saving_throw_auto_fail$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_roll_gm_request(text,text,text,text,integer)'::regprocedure
  );

  v_old:='  v_rage_strength_advantage boolean := false;';
  v_new:=v_old||E'\n  v_stunned_auto_fail boolean:=false;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_GM_SAVE_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  v_armor_rule_disadvantage := gm_s02.character_armor_roll_disadvantage(v_character,v_ability,v_skill);';
  v_new:=v_old||E'\n  IF p_request_kind=''check'' AND v_kind=''kurtarma'' AND v_ability IN (''str'',''dex'') THEN\n'
    ||E'    SELECT EXISTS (\n'
    ||E'      SELECT 1 FROM gm_combat.combatant_states cs\n'
    ||E'      JOIN gm_combat.encounters ce ON ce.room_id=cs.room_id AND ce.encounter_id=cs.encounter_id\n'
    ||E'      WHERE cs.room_id=v_room.id AND cs.actor_id=v_member::text AND ce.status=''active''\n'
    ||E'        AND EXISTS (\n'
    ||E'          SELECT 1 FROM jsonb_array_elements(coalesce(cs.conditions,''[]''::jsonb)) condition(value)\n'
    ||E'          WHERE lower(coalesce(condition.value->>''condition_id'',condition.value->>''conditionId'',condition.value #>> ''{}''))\n'
    ||E'            IN (''stunned'',''paralyzed'',''unconscious'')\n'
    ||E'        )\n'
    ||E'    ) INTO v_stunned_auto_fail;\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_GM_SAVE_STATE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      case when (v_result->>''total'')::integer >= v_dc then ''BAŞARILI'' else ''BAŞARISIZ'' end);';
  v_new:=E'      case when v_stunned_auto_fail then ''DURUM NEDENİYLE BAŞARISIZ''\n'
    ||E'        when (v_result->>''total'')::integer >= v_dc then ''BAŞARILI'' else ''BAŞARISIZ'' end);';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_GM_SAVE_LOG_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  v_result := v_result || jsonb_build_object(';
  v_new:=v_old||E'\n    ''auto_failure'',v_stunned_auto_fail,\n'
    ||E'    ''success'',CASE WHEN p_request_kind=''check'' AND v_kind=''kurtarma''\n'
    ||E'      THEN NOT v_stunned_auto_fail AND (v_result->>''total'')::integer>=v_dc ELSE null END,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_GM_SAVE_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_gm_saving_throw_auto_fail$;

CREATE OR REPLACE FUNCTION public.s02_monk_stunning_strike_v1(
  p_code text,
  p_invite text,
  p_request_id uuid,
  p_expected_encounter_revision bigint,
  p_expected_turn_revision bigint,
  p_attack_receipt_id uuid,
  p_strike_index integer DEFAULT 0
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_attack_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.monk_stunning_strike_receipts_2014%ROWTYPE;
  v_attack jsonb;
  v_strike jsonb;
  v_target_id text;
  v_level integer;
  v_wisdom integer;
  v_prof integer;
  v_dc integer;
  v_con integer;
  v_target_level integer;
  v_con_modifier integer;
  v_save_bonus integer;
  v_save_roll integer;
  v_save_total integer;
  v_immune boolean:=false;
  v_ki_resource gm_s02.class_feature_resources%ROWTYPE;
  v_ki_remaining integer;
  v_ki_state jsonb;
  v_character jsonb;
  v_approved_sheet jsonb;
  v_turn_revision bigint;
  v_encounter_revision bigint;
  v_owner_result jsonb;
  v_effects jsonb;
  v_old_role text;
  v_command_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_owner_request_id uuid:=gen_random_uuid();
  v_event_id uuid:=gen_random_uuid();
  v_result jsonb;
  v_request_digest text;
  v_key text;
  v_now timestamptz:=clock_timestamp();
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_attack_receipt_id IS NULL
     OR p_expected_encounter_revision IS NULL OR p_expected_encounter_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1
     OR p_strike_index IS NULL OR p_strike_index NOT BETWEEN 0 AND 2 THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_INPUT_INVALID';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:monk-stunning:'||v_room.id::text||':'||p_request_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:monk-stunning-hit:'||v_room.id::text||':'||
      p_attack_receipt_id::text||':'||p_strike_index::text,0));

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
      RETURN jsonb_build_object('status','conflict',
        'error_code','S02_MONK_STUNNING_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_existing.result||jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT * INTO v_existing
    FROM gm_s02.monk_stunning_strike_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member
     AND attack_receipt_id=p_attack_receipt_id AND strike_index=p_strike_index
   FOR UPDATE;
  IF FOUND THEN
    RETURN v_existing.result||jsonb_build_object(
      'status','duplicate','idempotent_replay',true,
      'original_request_id',v_existing.request_id
    );
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR UPDATE;
  IF NOT FOUND OR coalesce(v_encounter.initiative_state->>'status','')<>'active' THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STUNNING_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;
  IF v_encounter.revision IS DISTINCT FROM p_expected_encounter_revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_MONK_STUNNING_ENCOUNTER_REVISION_MISMATCH');
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   FOR UPDATE;
  IF NOT FOUND OR v_turn.actor_id<>v_member::text
     OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.turn_id IS NULL
     OR coalesce(v_encounter.initiative_state->>'current_actor_id','')<>v_member::text THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_MONK_STUNNING_NOT_CURRENT_TURN');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STUNNING_APPROVED_SHEET_REQUIRED');
  END IF;
  IF translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu')
       NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STUNNING_MONK_SHEET_REQUIRED');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level<5 OR v_level>20 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STUNNING_LEVEL_TOO_LOW');
  END IF;
  v_wisdom:=coalesce(nullif(v_binding.approved_sheet #>> '{abilityScores,wis}','')::integer,10);
  IF v_wisdom NOT BETWEEN 1 AND 30 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STUNNING_WISDOM_INVALID');
  END IF;
  v_prof:=2+floor((v_level-1)/4.0)::integer;
  v_dc:=8+v_prof+floor((v_wisdom-10)/2.0)::integer;

  SELECT character INTO v_character
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF v_character IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_STUNNING_PLAYER_CHARACTER_MISSING';
  END IF;
  SELECT * INTO v_attacker
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  IF NOT FOUND OR v_attacker.source_revision IS DISTINCT FROM v_binding.revision
     OR v_attacker.hit_points<=0 OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(coalesce(v_attacker.conditions,'[]'::jsonb)) c(value)
        WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
     ) THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STUNNING_ACTOR_CANNOT_ACT');
  END IF;

  SELECT * INTO v_attack_receipt
    FROM gm_s02.receipts
   WHERE id=p_attack_receipt_id AND room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_attack_receipt.consumed_at IS NULL
     OR v_attack_receipt.v5_combat_applied_at IS NULL
     OR v_attack_receipt.v5_combat_apply_result IS NULL
     OR coalesce(v_attack_receipt.v5_combat_apply_result->>'status','')
          NOT IN ('committed','duplicate')
     OR v_attack_receipt.result->>'roll_kind'<>'weapon_attack'
     OR v_attack_receipt.result->>'turn_id' IS DISTINCT FROM v_turn.turn_id::text THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STUNNING_APPLIED_CURRENT_TURN_ATTACK_REQUIRED');
  END IF;
  v_attack:=v_attack_receipt.result;
  IF coalesce((v_attack->>'monk_flurry')::boolean,false) THEN
    IF p_strike_index NOT BETWEEN 1 AND 2
       OR jsonb_typeof(v_attack->'monk_flurry_attacks') IS DISTINCT FROM 'array'
       OR jsonb_array_length(v_attack->'monk_flurry_attacks')<>2 THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_STUNNING_FLURRY_STRIKE_INDEX_INVALID');
    END IF;
    v_strike:=v_attack->'monk_flurry_attacks'->(p_strike_index-1);
    IF coalesce((v_strike->>'hit')::boolean,false) IS DISTINCT FROM true THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_STUNNING_HIT_REQUIRED');
    END IF;
    v_target_id:=v_strike->>'target_actor_id';
  ELSE
    IF p_strike_index<>0
       OR coalesce((v_attack->>'hit')::boolean,false) IS DISTINCT FROM true
       OR coalesce((v_attack->>'melee_weapon_attack')::boolean,false) IS DISTINCT FROM true THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_MONK_STUNNING_MELEE_HIT_REQUIRED');
    END IF;
    v_target_id:=v_attack->>'target_actor_id';
  END IF;
  IF nullif(v_target_id,'') IS NULL OR v_target_id=v_member::text THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STUNNING_TARGET_INVALID');
  END IF;

  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_target_id
   FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_MONK_STUNNING_TARGET_NO_LONGER_ACTIVE');
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) c(value)
     WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))='stunned'
  ) THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STUNNING_TARGET_ALREADY_STUNNED');
  END IF;
  v_immune:=coalesce(v_target.defenses->'conditionImmunities','[]'::jsonb) ? 'stunned';

  SELECT * INTO v_ki_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_ki_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_ki_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_ki_resource.reset_kind<>'short_or_long_rest'
     OR v_ki_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_MONK_STUNNING_NO_KI_REMAINING');
  END IF;

  v_ki_remaining:=v_ki_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=v_now
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';

  v_ki_state:=jsonb_build_object(
    'max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest'
  );
  v_character:=jsonb_set(
    v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_ki_state),true
  );
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STUNNING_PLAYER_RESOURCE_SYNC_FAILED'; END IF;

  v_approved_sheet:=jsonb_set(
    coalesce(v_binding.approved_sheet,'{}'::jsonb),'{classResources}',
    coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)
      ||jsonb_build_object('monk.ki',v_ki_state),true
  );
  UPDATE gm_s02.bindings
     SET approved_sheet=v_approved_sheet
   WHERE room_id=v_room.id AND member_id=v_member AND user_id=v_user
     AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STUNNING_APPROVED_RESOURCE_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
       jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
         'recharge','short_or_long_rest','last_spent_turn_id',v_turn.turn_id),true
     ),state_revision=state_revision+1,updated_at=v_now
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_MONK_STUNNING_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  UPDATE gm_combat.turn_economy
     SET revision=revision+1,updated_at=v_now
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND turn_id=v_turn.turn_id
   RETURNING revision INTO v_turn_revision;
  IF v_turn_revision IS NULL THEN RAISE EXCEPTION 'S02_MONK_STUNNING_TURN_REVISION_SYNC_FAILED'; END IF;

  IF v_target.actor_type='npc' THEN
    v_con:=coalesce(
      nullif(v_target.ability_scores->>'con','')::integer,
      nullif(v_target.sheet_snapshot #>> '{statBlock,abilityScores,con}','')::integer,10
    );
    v_con_modifier:=floor((v_con-10)/2.0)::integer;
    IF v_target.sheet_snapshot #> '{statBlock,savingThrowBonuses,con}' IS NOT NULL THEN
      v_save_bonus:=gm_combat.saving_throw_bonus_2014(
        coalesce(v_target.sheet_snapshot->'statBlock','{}'::jsonb),'con'
      );
    ELSE
      v_save_bonus:=v_con_modifier;
    END IF;
  ELSE
    v_con:=coalesce(
      nullif(v_target.ability_scores->>'con','')::integer,
      nullif(v_target.sheet_snapshot #>> '{abilityScores,con}','')::integer,10
    );
    v_con_modifier:=floor((v_con-10)/2.0)::integer;
    v_target_level:=coalesce(
      nullif(v_target.sheet_snapshot->>'level','')::integer,1
    );
    v_save_bonus:=v_con_modifier
      +CASE WHEN gm_combat.has_saving_throw_proficiency_2014(v_target.sheet_snapshot,'con')
          THEN 2+floor((v_target_level-1)/4.0)::integer ELSE 0 END
      +gm_combat.saving_throw_bonus_2014(v_target.sheet_snapshot,'con');
  END IF;
  IF v_con NOT BETWEEN 1 AND 30 THEN RAISE EXCEPTION 'S02_MONK_STUNNING_TARGET_CON_INVALID'; END IF;

  IF NOT v_immune THEN
    v_save_roll:=1+floor(random()*20)::integer;
    v_save_total:=v_save_roll+v_save_bonus;
  END IF;

  IF NOT v_immune AND v_save_total<v_dc THEN
    v_effects:=jsonb_build_array(jsonb_build_object(
      'type','condition_add',
      'target_actor_id',v_target.actor_id,
      'source_actor_id',v_member::text,
      'condition_id','stunned',
      'source_turn_id',v_turn.turn_id::text,
      'expires_at_source_turn_end',true
    ));
    v_key:='monk-stunning-strike:'||p_attack_receipt_id::text||':'||p_strike_index::text;
    v_owner_request_id:=gen_random_uuid();
    v_old_role:=current_setting('request.jwt.claim.role',true);
    PERFORM set_config('request.jwt.claim.role','service_role',true);
    v_owner_result:=public.gm_v5_apply_combat_effects_v1(
      v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
      v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_owner_request_id,
      v_key,'sha256:'||encode(sha256(convert_to(
        v_key||':'||v_target.actor_id||':'||v_turn.turn_id::text||':'||v_dc::text||':'||
        v_save_roll::text||':'||v_save_bonus::text,'UTF8')),'hex'),
      v_effects
    );
    PERFORM set_config('request.jwt.claim.role',
      coalesce(nullif(v_old_role,''),'authenticated'),true);
    IF v_owner_result->>'status'<>'committed' THEN
      RAISE EXCEPTION 'S02_MONK_STUNNING_COMBAT_OWNER_APPLY_FAILED: %',v_owner_result;
    END IF;
    v_encounter_revision:=(v_owner_result->>'resulting_revision')::bigint;
  ELSE
    v_encounter_revision:=v_encounter.revision+1;
    UPDATE gm_combat.encounters
       SET revision=v_encounter_revision,updated_at=v_now
     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id;
  END IF;

  v_result:=jsonb_build_object(
    'status','committed',
    'feature_key','monk_stunning_strike',
    'feature_outcome',CASE WHEN v_immune THEN 'immune'
      WHEN v_save_total<v_dc THEN 'stunned' ELSE 'saved' END,
    'attack_receipt_id',p_attack_receipt_id,
    'strike_index',p_strike_index,
    'attacker_actor_id',v_member::text,
    'target_actor_id',v_target.actor_id,
    'target_name',v_target.display_name,
    'save_ability','con',
    'save_dc',v_dc,
    'save_roll',v_save_roll,
    'save_bonus',v_save_bonus,
    'save_total',v_save_total,
    'save_success',CASE WHEN v_immune THEN null ELSE v_save_total>=v_dc END,
    'condition_applied',NOT v_immune AND v_save_total<v_dc,
    'condition_id',CASE WHEN NOT v_immune AND v_save_total<v_dc THEN 'stunned' ELSE null END,
    'duration',CASE WHEN NOT v_immune AND v_save_total<v_dc
      THEN 'until_end_of_monk_next_turn' ELSE null END,
    'ki_spent',1,'ki_remaining',v_ki_remaining,'ki_maximum',v_level,
    'turn_id',v_turn.turn_id,
    'turn_revision',v_turn_revision,
    'encounter_revision',v_encounter_revision,
    'combat_result',v_owner_result,
    'idempotent_replay',false
  );

  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,v_operation_id,v_command_id,v_encounter.encounter_id,
    v_encounter.world_id,v_encounter.campaign_id,v_room.id,
    v_encounter_revision,CASE WHEN v_owner_result IS NULL THEN 1 ELSE 2 END,
    'combat.class_feature.monk_stunning_strike.applied',v_result,'room'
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
    room_id,member_id,attack_receipt_id,strike_index,request_id,request_digest,result
  ) VALUES (
    v_room.id,v_member,p_attack_receipt_id,p_strike_index,p_request_id,v_request_digest,v_result
  );
  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_monk_stunning_strike_v1(text,text,uuid,bigint,bigint,uuid,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_monk_stunning_strike_v1(text,text,uuid,bigint,bigint,uuid,integer)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_monk_stunning_strike_v1(text,text,uuid,bigint,bigint,uuid,integer)
  TO authenticated;

COMMIT;
