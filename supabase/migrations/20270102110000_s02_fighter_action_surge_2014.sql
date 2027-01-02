-- D&D 5e 2014 Fighter Action Surge: short-rest resource, once-per-turn extra action,
-- and Combat Owner integration for weapon Attack actions and V5 action spells.
BEGIN;

ALTER TABLE gm_combat.turn_economy
  ADD COLUMN IF NOT EXISTS fighter_action_surge_available boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS fighter_action_surge_used boolean NOT NULL DEFAULT false;

COMMENT ON COLUMN gm_combat.turn_economy.fighter_action_surge_available IS
  'One additional action granted by the Fighter 2014 Action Surge feature; consumed by a second action owner.';
COMMENT ON COLUMN gm_combat.turn_economy.fighter_action_surge_used IS
  'Prevents more than one Action Surge activation during one turn, even for a level-17 Fighter with two uses per rest.';

CREATE OR REPLACE FUNCTION gm_combat.reset_fighter_action_surge_on_turn_change_2014()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,gm_combat
AS $fn$
BEGIN
  IF NEW.turn_id IS DISTINCT FROM OLD.turn_id THEN
    NEW.fighter_action_surge_available:=false;
    NEW.fighter_action_surge_used:=false;
  END IF;
  RETURN NEW;
END;
$fn$;
ALTER FUNCTION gm_combat.reset_fighter_action_surge_on_turn_change_2014() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.reset_fighter_action_surge_on_turn_change_2014()
  FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS gm_combat_reset_fighter_action_surge_on_turn_change_2014
  ON gm_combat.turn_economy;
CREATE TRIGGER gm_combat_reset_fighter_action_surge_on_turn_change_2014
BEFORE UPDATE OF turn_id ON gm_combat.turn_economy
FOR EACH ROW WHEN (OLD.turn_id IS DISTINCT FROM NEW.turn_id)
EXECUTE FUNCTION gm_combat.reset_fighter_action_surge_on_turn_change_2014();

ALTER TABLE gm_s02.class_feature_resources
  DROP CONSTRAINT IF EXISTS class_feature_resources_feature_key_check;
ALTER TABLE gm_s02.class_feature_resources
  ADD CONSTRAINT class_feature_resources_feature_key_check
  CHECK (feature_key IN ('second_wind','barbarian_rage','monk_ki','fighter_action_surge'));

CREATE OR REPLACE FUNCTION gm_s02.fighter_action_surge_level_2014(p_sheet jsonb)
RETURNS integer
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_class text;
  v_level integer:=0;
  v_entry jsonb;
BEGIN
  IF jsonb_typeof(p_sheet) IS DISTINCT FROM 'object' THEN RETURN 0; END IF;

  IF jsonb_typeof(p_sheet->'classLevels')='array' THEN
    FOR v_entry IN SELECT value FROM jsonb_array_elements(p_sheet->'classLevels')
    LOOP
      v_class:=translate(lower(btrim(coalesce(v_entry->>'class',v_entry->>'classId',
        v_entry->>'class_id',v_entry->>'name',''))),'çğıöşü','cgiosu');
      IF v_class IN ('fighter','savasci')
         AND coalesce(v_entry->>'level','') ~ '^[0-9]{1,2}$' THEN
        v_level:=greatest(v_level,(v_entry->>'level')::integer);
      END IF;
    END LOOP;
    IF v_level>0 THEN RETURN least(v_level,20); END IF;
    -- An explicit classLevels array is authoritative; do not infer Fighter level
    -- from a total character level when no Fighter entry exists.
    RETURN 0;
  END IF;

  v_class:=translate(lower(btrim(coalesce(p_sheet->>'class',''))),'çğıöşü','cgiosu');
  IF v_class NOT IN ('fighter','savasci') THEN RETURN 0; END IF;
  IF coalesce(p_sheet->>'level','') !~ '^[0-9]{1,2}$' THEN RETURN 0; END IF;
  v_level:=(p_sheet->>'level')::integer;
  RETURN CASE WHEN v_level BETWEEN 1 AND 20 THEN v_level ELSE 0 END;
END;
$fn$;
ALTER FUNCTION gm_s02.fighter_action_surge_level_2014(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_action_surge_level_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.fighter_action_surge_uses_2014(p_fighter_level integer)
RETURNS integer
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT CASE WHEN p_fighter_level>=17 THEN 2 WHEN p_fighter_level>=2 THEN 1 ELSE 0 END
$fn$;
ALTER FUNCTION gm_s02.fighter_action_surge_uses_2014(integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_action_surge_uses_2014(integer)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE gm_s02.fighter_action_surge_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  turn_id uuid NOT NULL,
  request_id uuid NOT NULL,
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id),
  CONSTRAINT gm_s02_fighter_action_surge_one_per_turn_uq
    UNIQUE(room_id,member_id,encounter_id,turn_id)
);
ALTER TABLE gm_s02.fighter_action_surge_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_action_surge_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_action_surge_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_action_surge_v1(
  p_code text,
  p_invite text,
  p_request_id uuid,
  p_expected_encounter_revision bigint,
  p_expected_turn_revision bigint
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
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
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_existing gm_s02.fighter_action_surge_receipts_2014%ROWTYPE;
  v_fighter_level integer;
  v_maximum integer;
  v_remaining integer;
  v_result jsonb;
BEGIN
  IF p_request_id IS NULL
     OR p_expected_encounter_revision IS NULL OR p_expected_turn_revision IS NULL THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_ACTION_SURGE_REQUEST_INVALID');
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROOM_OR_INVITE_INVALID');
  END IF;

  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_s02:fighter-action-surge:'||v_room.id::text||':'||v_member::text,0));

  SELECT * INTO v_existing
    FROM gm_s02.fighter_action_surge_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id;
  IF FOUND THEN
    RETURN v_existing.result || jsonb_build_object('status','duplicate');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_FIGHTER_ACTION_SURGE_APPROVED_SHEET_REQUIRED');
  END IF;

  v_fighter_level:=gm_s02.fighter_action_surge_level_2014(v_binding.approved_sheet);
  IF v_fighter_level<2 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_ACTION_SURGE_FIGHTER_LEVEL_REQUIRED');
  END IF;
  v_maximum:=gm_s02.fighter_action_surge_uses_2014(v_fighter_level);

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_ACTION_SURGE_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;
  IF v_encounter.revision IS DISTINCT FROM p_expected_encounter_revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_FIGHTER_ACTION_SURGE_ENCOUNTER_REVISION_CHANGED',
      'current_encounter_revision',v_encounter.revision);
  END IF;
  IF coalesce(v_encounter.initiative_state->>'current_actor_id',
       v_encounter.initiative_state->'order'
         ->greatest(coalesce(nullif(v_encounter.initiative_state->>'turn_index','')::integer,0),0)
         ->>'actor_id') IS DISTINCT FROM v_member::text THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_ACTION_SURGE_NOT_CURRENT_TURN');
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   FOR UPDATE;
  IF NOT FOUND OR v_turn.actor_id IS DISTINCT FROM v_member::text
     OR v_turn.turn_id IS NULL THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_FIGHTER_ACTION_SURGE_TURN_ECONOMY_MISSING');
  END IF;
  IF v_turn.revision IS DISTINCT FROM p_expected_turn_revision
     OR v_turn.turn_id::text IS DISTINCT FROM v_encounter.initiative_state->>'turn_id' THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_FIGHTER_ACTION_SURGE_TURN_REVISION_CHANGED',
      'current_turn_revision',v_turn.revision);
  END IF;
  IF v_turn.fighter_action_surge_used THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_ACTION_SURGE_ALREADY_USED_THIS_TURN');
  END IF;
  IF v_turn.fighter_action_surge_available THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_FIGHTER_ACTION_SURGE_ACTION_ALREADY_AVAILABLE');
  END IF;

  SELECT * INTO v_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR v_state.actor_type<>'player' OR v_state.hit_points<=0
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(coalesce(v_state.conditions,'[]'::jsonb)) c(value)
        WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
     ) THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_ACTION_SURGE_ACTOR_CANNOT_ACT');
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
  ) VALUES (
    v_room.id,v_member,'fighter_action_surge',v_maximum,v_maximum,
    'short_or_long_rest',v_binding.revision
  )
  ON CONFLICT(room_id,member_id,feature_key) DO NOTHING;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='fighter_action_surge'
   FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_FIGHTER_ACTION_SURGE_RESOURCE_MISSING');
  END IF;

  v_remaining:=greatest(0,least(v_maximum,
    v_resource.uses_remaining+greatest(0,v_maximum-v_resource.maximum_uses)));
  IF v_resource.maximum_uses IS DISTINCT FROM v_maximum
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.source_revision IS DISTINCT FROM v_binding.revision THEN
    UPDATE gm_s02.class_feature_resources
       SET maximum_uses=v_maximum,uses_remaining=v_remaining,
           reset_kind='short_or_long_rest',source_revision=v_binding.revision,
           updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND member_id=v_member
       AND feature_key='fighter_action_surge';
  END IF;
  IF v_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_ACTION_SURGE_NO_USES',
      'uses_remaining',0,'maximum_uses',v_maximum);
  END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='fighter_action_surge';

  UPDATE gm_combat.turn_economy
     SET fighter_action_surge_available=true,
         fighter_action_surge_used=true,
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  UPDATE public.dnd_players AS player
     SET character=jsonb_set(
       coalesce(player.character,'{}'::jsonb),'{classResources}',
       coalesce(player.character->'classResources','{}'::jsonb) ||
         jsonb_build_object('fighter.action_surge',
           jsonb_build_object('max',v_maximum,'current',v_remaining-1,
             'recharge','short_or_long_rest')),
       true)
   WHERE player.id=v_member AND player.room_id=v_room.id AND player.role='player';

  v_result:=jsonb_build_object(
    'status','committed','feature_key','fighter_action_surge',
    'fighter_level',v_fighter_level,'maximum_uses',v_maximum,
    'uses_remaining',v_remaining-1,'action_surge_available',true,
    'turn_id',v_turn.turn_id,'resulting_turn_revision',v_turn.revision+1
  );
  INSERT INTO gm_s02.fighter_action_surge_receipts_2014(
    room_id,member_id,encounter_id,turn_id,request_id,result
  ) VALUES (
    v_room.id,v_member,v_encounter.encounter_id,v_turn.turn_id,p_request_id,v_result
  );
  RETURN v_result;
END;
$fn$;

ALTER FUNCTION public.s02_fighter_action_surge_v1(text,text,uuid,bigint,bigint) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_action_surge_v1(text,text,uuid,bigint,bigint)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_fighter_action_surge_v1(text,text,uuid,bigint,bigint)
  TO authenticated;

-- Action Surge is restored by either a short or long rest through the existing
-- unanimous-rest owner. Keep the feature resource and displayed player snapshot aligned.
DO $patch_fighter_action_surge_rest_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_apply_class_feature_rest_v1(text,text,text)'::regprocedure
  );

  IF position('v_action_surge_uses integer;' IN v_definition)=0 THEN
    v_old:='  v_binding gm_s02.bindings%ROWTYPE;';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_REST_DECLARATION_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,
      v_old||E'\n  v_action_surge_uses integer;');
  END IF;

  v_old:=E'  IF EXISTS (\n'
    ||E'    SELECT 1 FROM gm_combat.encounters\n'
    ||E'     WHERE room_id=v_room.id AND status IN (''collecting_initiative'',''active'',''paused'')\n'
    ||E'  ) THEN RAISE EXCEPTION ''S02_CLASS_FEATURE_REST_COMBAT_ACTIVE''; END IF;';
  v_new:=v_old||E'\n\n'
    ||E'  IF v_class IN (''fighter'',''savasci'') THEN\n'
    ||E'    v_action_surge_uses:=gm_s02.fighter_action_surge_uses_2014(v_level);\n'
    ||E'    INSERT INTO gm_s02.class_feature_resources(\n'
    ||E'      room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision,last_rest_request_id\n'
    ||E'    ) VALUES (v_room.id,v_member,''fighter_action_surge'',v_action_surge_uses,\n'
    ||E'      v_action_surge_uses,''short_or_long_rest'',v_binding.revision,p_request_id)\n'
    ||E'    ON CONFLICT(room_id,member_id,feature_key) DO UPDATE\n'
    ||E'      SET maximum_uses=EXCLUDED.maximum_uses,uses_remaining=EXCLUDED.uses_remaining,\n'
    ||E'          reset_kind=''short_or_long_rest'',source_revision=EXCLUDED.source_revision,\n'
    ||E'          last_rest_request_id=EXCLUDED.last_rest_request_id,updated_at=clock_timestamp()\n'
    ||E'      WHERE gm_s02.class_feature_resources.last_rest_request_id IS DISTINCT FROM EXCLUDED.last_rest_request_id;\n'
    ||E'    UPDATE public.dnd_players player SET character=jsonb_set(\n'
    ||E'      coalesce(player.character,''{}''::jsonb),''{classResources}'',\n'
    ||E'      coalesce(player.character->''classResources'',''{}''::jsonb)||jsonb_build_object(\n'
    ||E'        ''fighter.action_surge'',jsonb_build_object(''max'',v_action_surge_uses,\n'
    ||E'          ''current'',v_action_surge_uses,''recharge'',''short_or_long_rest'')),true)\n'
    ||E'     WHERE player.id=v_member AND player.room_id=v_room.id AND player.role=''player'';\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_REST_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_fighter_action_surge_rest_2014$;

-- An Attack action already spent by the Fighter remains spent. The one extra
-- action is a separate token; it starts a second, independent Extra Attack/Loading budget.
DO $patch_fighter_action_surge_weapon_attack_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\\r',''
  );

  v_old:='  v_action_used boolean;';
  v_new:=v_old||E'\\n  v_action_surge_available boolean:=false;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_ATTACK_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Extra Attack/Loading migration has already widened this dynamic SELECT.
  -- Append the Action Surge token without disturbing its existing turn counters.
  v_old:=E'  EXECUTE ''SELECT action_used,bonus_action_used,two_weapon_attack_eligible,attack_action_weapon_instance_id,\\n'
    ||E'      attack_action_attacks_remaining,attack_action_attacks_total,attack_action_loading_weapon_ids,attack_action_weapon_instance_ids\\n'
    ||E'    FROM gm_combat.turn_economy\\n'
    ||E'    WHERE encounter_id=$1 AND room_id=$2 AND actor_id=$3 FOR UPDATE''\\n'
    ||E'    INTO v_action_used,v_bonus_action_used,v_turn_two_weapon_attack_eligible,v_turn_attack_weapon_instance_id,\\n'
    ||E'      v_turn_attack_action_attacks_remaining,v_turn_attack_action_attacks_total,\\n'
    ||E'      v_turn_attack_action_loading_weapon_ids,v_turn_attack_action_weapon_instance_ids\\n'
    ||E'    USING v_encounter.encounter_id,v_room.id,v_member::text;';
  v_new:=E'  EXECUTE ''SELECT action_used,bonus_action_used,two_weapon_attack_eligible,attack_action_weapon_instance_id,\\n'
    ||E'      attack_action_attacks_remaining,attack_action_attacks_total,attack_action_loading_weapon_ids,attack_action_weapon_instance_ids,\\n'
    ||E'      fighter_action_surge_available\\n'
    ||E'    FROM gm_combat.turn_economy\\n'
    ||E'    WHERE encounter_id=$1 AND room_id=$2 AND actor_id=$3 FOR UPDATE''\\n'
    ||E'    INTO v_action_used,v_bonus_action_used,v_turn_two_weapon_attack_eligible,v_turn_attack_weapon_instance_id,\\n'
    ||E'      v_turn_attack_action_attacks_remaining,v_turn_attack_action_attacks_total,\\n'
    ||E'      v_turn_attack_action_loading_weapon_ids,v_turn_attack_action_weapon_instance_ids,\\n'
    ||E'      v_action_surge_available\\n'
    ||E'    USING v_encounter.encounter_id,v_room.id,v_member::text;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_ATTACK_QUERY_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='IF v_turn_attack_action_attacks_remaining<1 THEN';
  v_new:='IF v_turn_attack_action_attacks_remaining<1 AND NOT v_action_surge_available THEN';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_EXTRA_ATTACK_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='IF v_action_used AND v_turn_attack_action_attacks_remaining<1 THEN';
  v_new:='IF v_action_used AND v_turn_attack_action_attacks_remaining<1 AND NOT v_action_surge_available THEN';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_ATTACK_COUNT_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_fighter_action_surge_weapon_attack_2014$;

-- The Combat Owner consumes the Surge token only when the regular Attack action
-- and every Extra Attack in it have already been used.
DO $patch_fighter_action_surge_attack_owner_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('gm_combat.consume_attack_action_before_receipt_apply_v1()'::regprocedure),
    E'\r',''
  );

  v_old:=E'    IF v_turn.action_used THEN\n'
    ||E'      IF v_turn.attack_action_attacks_remaining<1 THEN';
  v_new:=E'    IF v_turn.action_used AND v_turn.attack_action_attacks_remaining<1\n'
    ||E'       AND v_turn.fighter_action_surge_available THEN\n'
    ||E'      v_weapon_ids:=ARRAY[v_weapon_instance_id];\n'
    ||E'      v_loading_ids:=CASE WHEN v_weapon_loading\n'
    ||E'        THEN ARRAY[v_weapon_instance_id] ELSE ARRAY[]::text[] END;\n'
    ||E'      UPDATE gm_combat.turn_economy\n'
    ||E'         SET fighter_action_surge_available=false,\n'
    ||E'             attack_action_attacks_total=v_attack_count,\n'
    ||E'             attack_action_attacks_remaining=v_attack_count-1,\n'
    ||E'             attack_action_weapon_instance_ids=v_weapon_ids,\n'
    ||E'             attack_action_loading_weapon_ids=v_loading_ids,\n'
    ||E'             two_weapon_attack_eligible=v_two_weapon_eligible,\n'
    ||E'             attack_action_weapon_instance_id=CASE WHEN v_two_weapon_eligible\n'
    ||E'               THEN v_weapon_instance_id ELSE NULL END,\n'
    ||E'             revision=revision+1,updated_at=clock_timestamp()\n'
    ||E'       WHERE encounter_id=v_encounter_id AND room_id=NEW.room_id;\n'
    ||E'      RETURN NEW;\n'
    ||E'    END IF;\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_ATTACK_OWNER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_fighter_action_surge_attack_owner_2014$;

-- An action-time V5 spell may spend the separate Surge action only after the
-- ordinary action has been consumed. Bonus-action spell restrictions remain intact.
DO $patch_fighter_action_surge_spell_owner_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb)'::regprocedure),
    E'\r',''
  );

  v_old:=E'  IF v_spell.casting_time_kind=''action'' THEN\n'
    ||E'    IF v_turn.action_used THEN\n'
    ||E'      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n'
    ||E'        ''error_code'',''SPELL_ACTION_ALREADY_USED'');\n'
    ||E'    END IF;';
  v_new:=E'  IF v_spell.casting_time_kind=''action'' THEN\n'
    ||E'    IF v_turn.action_used AND NOT v_turn.fighter_action_surge_available THEN\n'
    ||E'      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n'
    ||E'        ''error_code'',''SPELL_ACTION_ALREADY_USED'');\n'
    ||E'    END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_SPELL_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  UPDATE gm_combat.turn_economy\n'
    ||E'     SET action_used=CASE WHEN v_turn_action THEN true ELSE action_used END,\n'
    ||E'         bonus_action_used=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_used END,\n'
    ||E'         bonus_action_spell_cast=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_spell_cast END,\n'
    ||E'         leveled_spell_cast=CASE WHEN v_spell_level>0 THEN true ELSE leveled_spell_cast END,\n'
    ||E'         action_spell_cast=CASE WHEN v_turn_action THEN true ELSE action_spell_cast END,\n'
    ||E'         revision=revision+1,updated_at=v_now\n'
    ||E'   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;';
  v_new:=E'  UPDATE gm_combat.turn_economy\n'
    ||E'     SET action_used=CASE WHEN v_turn_action THEN true ELSE action_used END,\n'
    ||E'         fighter_action_surge_available=CASE\n'
    ||E'           WHEN v_turn_action AND v_turn.action_used THEN false\n'
    ||E'           ELSE fighter_action_surge_available END,\n'
    ||E'         bonus_action_used=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_used END,\n'
    ||E'         bonus_action_spell_cast=CASE WHEN v_turn_bonus THEN true ELSE bonus_action_spell_cast END,\n'
    ||E'         leveled_spell_cast=CASE WHEN v_spell_level>0 THEN true ELSE leveled_spell_cast END,\n'
    ||E'         action_spell_cast=CASE WHEN v_turn_action THEN true ELSE action_spell_cast END,\n'
    ||E'         revision=revision+1,updated_at=v_now\n'
    ||E'   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_SPELL_CONSUME_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_fighter_action_surge_spell_owner_2014$;


-- Other server-owned actions can also spend Action Surge. Dodge and spell-attack
-- receipt creation must agree with the same turn-scoped action token.
DO $patch_fighter_action_surge_dodge_owner_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_dodge_action_v1(text,text,uuid,bigint,bigint)'::regprocedure),
    E'\\r',''
  );

  v_old:=E'  IF v_turn.action_used THEN\\n'
    ||E'    RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''S02_DODGE_ACTION_ALREADY_SPENT'');\\n'
    ||E'  END IF;';
  v_new:=E'  IF v_turn.action_used AND NOT v_turn.fighter_action_surge_available THEN\\n'
    ||E'    RETURN jsonb_build_object(''status'',''rejected'',''error_code'',''S02_DODGE_ACTION_ALREADY_SPENT'');\\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_DODGE_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  UPDATE gm_combat.turn_economy\\n'
    ||E'     SET action_used=true,revision=revision+1,updated_at=clock_timestamp()\\n'
    ||E'   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id\\n'
    ||E'   RETURNING revision INTO v_turn_revision;';
  v_new:=E'  UPDATE gm_combat.turn_economy\\n'
    ||E'     SET action_used=true,\\n'
    ||E'         fighter_action_surge_available=CASE WHEN v_turn.action_used THEN false ELSE fighter_action_surge_available END,\\n'
    ||E'         revision=revision+1,updated_at=clock_timestamp()\\n'
    ||E'   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id\\n'
    ||E'   RETURNING revision INTO v_turn_revision;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_DODGE_CONSUME_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_fighter_action_surge_dodge_owner_2014$;

DO $patch_fighter_action_surge_spell_attack_receipt_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure),
    E'\\r',''
  );

  v_old:=E'  IF (v_spell.casting_time_kind=''action'' AND v_turn.action_used)\\n'
    ||E'     OR (v_spell.casting_time_kind=''bonus_action'' AND v_turn.bonus_action_used)\\n'
    ||E'     OR v_spell.casting_time_kind NOT IN (''action'',''bonus_action'') THEN';
  v_new:=E'  IF (v_spell.casting_time_kind=''action'' AND v_turn.action_used AND NOT v_turn.fighter_action_surge_available)\\n'
    ||E'     OR (v_spell.casting_time_kind=''bonus_action'' AND v_turn.bonus_action_used)\\n'
    ||E'     OR v_spell.casting_time_kind NOT IN (''action'',''bonus_action'') THEN';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_ACTION_SURGE_SPELL_ATTACK_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_fighter_action_surge_spell_attack_receipt_2014$;

NOTIFY pgrst,'reload schema';
COMMIT;
