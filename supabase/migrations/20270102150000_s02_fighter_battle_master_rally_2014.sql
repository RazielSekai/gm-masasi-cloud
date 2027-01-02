-- D&D 5e 2014 Battle Master: Superiority Dice pool and the Rally maneuver.
-- The first maneuver slice grants temporary HP to the Battle Master themself.
BEGIN;

ALTER TABLE gm_s02.class_feature_resources
  DROP CONSTRAINT IF EXISTS class_feature_resources_feature_key_check;
ALTER TABLE gm_s02.class_feature_resources
  ADD CONSTRAINT class_feature_resources_feature_key_check
  CHECK (feature_key IN (
    'second_wind','barbarian_rage','monk_ki','fighter_action_surge',
    'fighter_indomitable','fighter_superiority_dice'
  ));

CREATE TABLE gm_s02.fighter_battle_master_maneuver_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  turn_id uuid NOT NULL,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  maneuver_id text NOT NULL CHECK (maneuver_id='rally'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id)
);
ALTER TABLE gm_s02.fighter_battle_master_maneuver_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_battle_master_maneuver_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_battle_master_maneuver_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.fighter_battle_master_level_2014(p_sheet jsonb)
RETURNS integer
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog,gm_s02
AS $fn$
DECLARE
  v_level integer:=0;
  v_class text;
  v_entry jsonb;
BEGIN
  IF jsonb_typeof(p_sheet) IS DISTINCT FROM 'object' THEN RETURN 0; END IF;

  IF coalesce(p_sheet #>> '{classProgressionV1,classes,fighter,classLevel}','')
       ~ '^[0-9]{1,2}$' THEN
    v_level:=(p_sheet #>> '{classProgressionV1,classes,fighter,classLevel}')::integer;
    IF v_level BETWEEN 1 AND 20 THEN RETURN v_level; END IF;
  END IF;

  IF jsonb_typeof(p_sheet->'classLevels')='object' THEN
    v_level:=greatest(
      CASE WHEN coalesce(p_sheet->'classLevels'->>'fighter','') ~ '^[0-9]{1,2}
    FOR v_entry IN SELECT value FROM jsonb_array_elements(p_sheet->'classLevels')
    LOOP
      v_class:=translate(lower(btrim(coalesce(
        v_entry->>'class',v_entry->>'classId',v_entry->>'class_id',v_entry->>'name',''
      ))),'çğıöşü','cgiosu');
      IF v_class IN ('fighter','savasci')
         AND coalesce(v_entry->>'level','') ~ '^[0-9]{1,2}$' THEN
        v_level:=greatest(v_level,(v_entry->>'level')::integer);
      END IF;
    END LOOP;
    RETURN least(v_level,20);
  END IF;

  v_class:=translate(lower(btrim(coalesce(p_sheet->>'class',''))),'çğıöşü','cgiosu');
  IF v_class NOT IN ('fighter','savasci')
     OR coalesce(p_sheet->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN 0;
  END IF;
  v_level:=(p_sheet->>'level')::integer;
  RETURN CASE WHEN v_level BETWEEN 1 AND 20 THEN v_level ELSE 0 END;
END;
$fn$;
ALTER FUNCTION gm_s02.fighter_battle_master_level_2014(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_battle_master_level_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.fighter_battle_master_is_2014(p_sheet jsonb)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT translate(lower(btrim(coalesce(
    p_sheet #>> '{classProgressionV1,classes,fighter,subclass}',
    p_sheet #>> '{subclasses,fighter,name}',
    p_sheet #>> '{subclasses,fighter,id}',
    p_sheet #>> '{subclasses,fighter,shortName}',
    p_sheet #>> '{classChoices,fighter,subclass,name}',
    p_sheet #>> '{classChoices,fighter,subclass,id}',
    p_sheet #>> '{classChoices,fighter,subclass,shortName}',
    p_sheet #>> '{classChoices,fighter,subclass}',
    p_sheet #>> '{classChoices,fighter,subclassName}',
    CASE WHEN translate(lower(btrim(coalesce(p_sheet->>'class',''))),'çğıöşü','cgiosu')
      IN ('fighter','savasci') THEN coalesce(p_sheet->>'subclass',p_sheet->>'subclassName','')
      ELSE '' END,
    ''
  ))),'çğıöşü','cgiosu') IN ('savas ustadi','battle master','battlemaster')
$fn$;
ALTER FUNCTION gm_s02.fighter_battle_master_is_2014(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_battle_master_is_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.fighter_battle_master_maneuver_count_2014(p_level integer)
RETURNS integer
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT CASE WHEN p_level>=15 THEN 9 WHEN p_level>=10 THEN 7
              WHEN p_level>=7 THEN 5 WHEN p_level>=3 THEN 3 ELSE 0 END
$fn$;
ALTER FUNCTION gm_s02.fighter_battle_master_maneuver_count_2014(integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_battle_master_maneuver_count_2014(integer)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.fighter_battle_master_dice_count_2014(p_level integer)
RETURNS integer
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT CASE WHEN p_level>=15 THEN 6 WHEN p_level>=7 THEN 5
              WHEN p_level>=3 THEN 4 ELSE 0 END
$fn$;
ALTER FUNCTION gm_s02.fighter_battle_master_dice_count_2014(integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_battle_master_dice_count_2014(integer)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.fighter_battle_master_die_sides_2014(p_level integer)
RETURNS integer
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT CASE WHEN p_level>=18 THEN 12 WHEN p_level>=10 THEN 10
              WHEN p_level>=3 THEN 8 ELSE 0 END
$fn$;
ALTER FUNCTION gm_s02.fighter_battle_master_die_sides_2014(integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_battle_master_die_sides_2014(integer)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_battle_master_rally_v1(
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
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_existing gm_s02.fighter_battle_master_maneuver_receipts_2014%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_character jsonb;
  v_maneuvers jsonb;
  v_fighter_level integer;
  v_maneuver_count integer;
  v_maximum integer;
  v_remaining integer;
  v_sides integer;
  v_charisma integer;
  v_charisma_modifier integer;
  v_roll integer;
  v_temporary_hp integer;
  v_new_revision bigint;
  v_command_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_owner_request_id uuid:=gen_random_uuid();
  v_effects jsonb;
  v_old_role text;
  v_combat_result jsonb;
  v_request_digest text;
  v_idempotency_key text;
  v_resource_state jsonb;
  v_result jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR auth.uid() IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL
     OR p_expected_encounter_revision IS NULL OR p_expected_encounter_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_REQUEST_INVALID');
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

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_s02:fighter-battle-master-rally:'||v_room.id::text||':'||v_member::text||':'||p_request_id::text,0));

  v_request_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
    'feature','fighter_battle_master_rally_2014',
    'request_id',p_request_id,
    'expected_encounter_revision',p_expected_encounter_revision,
    'expected_turn_revision',p_expected_turn_revision
  )::text,'UTF8')),'hex');
  SELECT * INTO v_existing
    FROM gm_s02.fighter_battle_master_maneuver_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>v_request_digest
       OR v_existing.maneuver_id<>'rally' THEN
      RETURN jsonb_build_object('status','conflict',
        'error_code','S02_FIGHTER_BATTLE_MASTER_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_existing.result||jsonb_build_object('status','duplicate','idempotent_replay',true);
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_FIGHTER_BATTLE_MASTER_APPROVED_SHEET_REQUIRED');
  END IF;

  v_fighter_level:=gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet);
  IF v_fighter_level<3 OR NOT gm_s02.fighter_battle_master_is_2014(v_binding.approved_sheet) THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_SUBCLASS_REQUIRED');
  END IF;

  v_maneuvers:=v_binding.approved_sheet #> '{classChoices,fighter,maneuvers}';
  v_maneuver_count:=gm_s02.fighter_battle_master_maneuver_count_2014(v_fighter_level);
  IF jsonb_typeof(v_maneuvers) IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_MANEUVERS_NOT_CONFIGURED',
      'required_maneuvers',v_maneuver_count);
  END IF;
  IF jsonb_array_length(v_maneuvers)<>v_maneuver_count
     OR (SELECT count(DISTINCT value) FROM jsonb_array_elements_text(v_maneuvers))<>v_maneuver_count
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements_text(v_maneuvers) m(value)
        WHERE m.value NOT IN (
          'commanders_strike','disarming_attack','distracting_strike','evasive_footwork',
          'feinting_attack','goading_attack','lunging_attack','maneuvering_attack',
          'menacing_attack','parry','precision_attack','pushing_attack','rally',
          'riposte','sweeping_attack','trip_attack'
        )
     ) THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_MANEUVERS_NOT_CONFIGURED',
      'required_maneuvers',v_maneuver_count);
  END IF;
  IF NOT (v_maneuvers ? 'rally') THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_RALLY_NOT_LEARNED');
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;
  IF v_encounter.revision IS DISTINCT FROM p_expected_encounter_revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_FIGHTER_BATTLE_MASTER_ENCOUNTER_REVISION_CHANGED',
      'current_encounter_revision',v_encounter.revision);
  END IF;
  IF coalesce(v_encounter.initiative_state->>'current_actor_id',
       v_encounter.initiative_state->'order'
         ->greatest(coalesce(nullif(v_encounter.initiative_state->>'turn_index','')::integer,0),0)
         ->>'actor_id') IS DISTINCT FROM v_member::text THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_NOT_CURRENT_TURN');
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   FOR UPDATE;
  IF NOT FOUND OR v_turn.actor_id IS DISTINCT FROM v_member::text
     OR v_turn.turn_id IS NULL
     OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_FIGHTER_BATTLE_MASTER_TURN_REVISION_CHANGED');
  END IF;
  IF v_turn.bonus_action_used THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_BONUS_ACTION_SPENT');
  END IF;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  IF NOT FOUND OR v_actor.source_revision IS DISTINCT FROM v_binding.revision
     OR v_actor.hit_points<=0
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_actor.conditions)='array' THEN v_actor.conditions ELSE '[]'::jsonb END) c(value)
        WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
     ) THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_ACTOR_CANNOT_ACT');
  END IF;

  v_maximum:=gm_s02.fighter_battle_master_dice_count_2014(v_fighter_level);
  v_sides:=gm_s02.fighter_battle_master_die_sides_2014(v_fighter_level);
  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='fighter_superiority_dice'
   FOR UPDATE;
  IF NOT FOUND THEN
    INSERT INTO gm_s02.class_feature_resources(
      room_id,member_id,feature_key,maximum_uses,uses_remaining,
      reset_kind,source_revision
    ) VALUES (
      v_room.id,v_member,'fighter_superiority_dice',v_maximum,v_maximum,
      'short_or_long_rest',v_binding.revision
    ) RETURNING * INTO v_resource;
  ELSE
    v_remaining:=least(v_maximum,v_resource.uses_remaining);
    UPDATE gm_s02.class_feature_resources
       SET maximum_uses=v_maximum,uses_remaining=v_remaining,
           reset_kind='short_or_long_rest',source_revision=v_binding.revision,
           updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND member_id=v_member
       AND feature_key='fighter_superiority_dice'
     RETURNING * INTO v_resource;
  END IF;
  v_remaining:=v_resource.uses_remaining;
  IF v_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_NO_SUPERIORITY_DICE',
      'maximum_uses',v_maximum,'uses_remaining',v_remaining);
  END IF;

  v_charisma:=coalesce(
    nullif(v_binding.approved_sheet->'abilityScores'->>'cha','')::integer,
    nullif(v_binding.approved_sheet->'abilityScores'->>'charisma','')::integer,
    nullif(v_binding.approved_sheet->>'cha','')::integer,10
  );
  IF v_charisma NOT BETWEEN 1 AND 30 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_CHARISMA_INVALID');
  END IF;
  v_charisma_modifier:=floor((v_charisma-10)::numeric/2)::integer;
  v_roll:=1+floor(random()*v_sides)::integer;
  v_temporary_hp:=greatest(0,v_roll+v_charisma_modifier);

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','temporary_hp',
    'target_actor_id',v_member::text,
    'source_actor_id',v_member::text,
    'amount',v_temporary_hp
  ));
  v_idempotency_key:='fighter-battle-master-rally:'||p_request_id::text;
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_combat_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_owner_request_id,
    v_idempotency_key,v_request_digest,v_effects
  );
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_combat_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_COMBAT_OWNER_FAILED: %',v_combat_result;
  END IF;
  v_new_revision:=coalesce(nullif(v_combat_result->>'resulting_revision','')::bigint,v_encounter.revision+1);

  UPDATE gm_combat.turn_economy
     SET bonus_action_used=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND turn_id=v_turn.turn_id
     AND revision=p_expected_turn_revision AND bonus_action_used=false;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_BONUS_ACTION_ATOMICITY_FAILED';
  END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='fighter_superiority_dice';

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND OR v_player.character IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_PLAYER_CHARACTER_MISSING';
  END IF;
  v_character:=v_player.character;
  v_resource_state:=jsonb_build_object(
    'max',v_maximum,'current',v_remaining-1,'recharge','short_or_long_rest',
    'die','d'||v_sides
  );
  v_character:=jsonb_set(
    v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)
      ||jsonb_build_object('fighter.superiority_dice',v_resource_state),true
  );
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';

  UPDATE gm_s02.bindings
     SET approved_sheet=v_character||jsonb_build_object(
       's02SkillRanks',coalesce(v_binding.approved_sheet->'s02SkillRanks','{}'::jsonb)
     )
   WHERE room_id=v_room.id AND member_id=v_member
     AND user_id=v_user AND revision=v_binding.revision
     AND approved_revision=v_binding.approved_revision;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),
       '{fighter_superiority_dice}',v_resource_state,true),
       state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_result:=jsonb_build_object(
    'status','committed','maneuver_id','rally','maneuver_name','Toparla',
    'superiority_die','d'||v_sides,'roll',v_roll,
    'charisma_modifier',v_charisma_modifier,
    'temporary_hp_amount',v_temporary_hp,
    'temporary_hp_before',v_actor.temporary_hit_points,
    'temporary_hp_after',greatest(v_actor.temporary_hit_points,v_temporary_hp),
    'uses_remaining',v_remaining-1,'maximum_uses',v_maximum,
    'bonus_action_used',true,'encounter_revision',v_new_revision,
    'combat_owner',v_combat_result
  );
  INSERT INTO gm_s02.fighter_battle_master_maneuver_receipts_2014(
    room_id,member_id,encounter_id,turn_id,request_id,request_digest,maneuver_id,result
  ) VALUES (
    v_room.id,v_member,v_encounter.encounter_id,v_turn.turn_id,
    p_request_id,v_request_digest,'rally',v_result
  );
  RETURN v_result;
END;
$fn$;
ALTER FUNCTION public.s02_fighter_battle_master_rally_v1(text,text,uuid,bigint,bigint) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_battle_master_rally_v1(text,text,uuid,bigint,bigint)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_fighter_battle_master_rally_v1(text,text,uuid,bigint,bigint)
  TO authenticated;

-- Keep the Superiority Dice ledger in step with the unanimous short/long rest.
DO $patch_fighter_battle_master_rest_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_apply_class_feature_rest_v1(text,text,text)'::regprocedure),
    E'\r',''
  );

  v_old:=$old$
  IF v_class NOT IN ('fighter','savasci') THEN
    RETURN v_rest_result;
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
$old$;
  v_new:=$new$
  IF gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)>=3
     AND gm_s02.fighter_battle_master_is_2014(v_binding.approved_sheet) THEN
    INSERT INTO gm_s02.class_feature_resources(
      room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,
      source_revision,last_rest_request_id
    ) VALUES (
      v_room.id,v_member,'fighter_superiority_dice',
      gm_s02.fighter_battle_master_dice_count_2014(
        gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
      gm_s02.fighter_battle_master_dice_count_2014(
        gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
      'short_or_long_rest',v_binding.revision,p_request_id
    )
    ON CONFLICT(room_id,member_id,feature_key) DO UPDATE
      SET maximum_uses=EXCLUDED.maximum_uses,uses_remaining=EXCLUDED.uses_remaining,
          reset_kind='short_or_long_rest',source_revision=EXCLUDED.source_revision,
          last_rest_request_id=EXCLUDED.last_rest_request_id,updated_at=clock_timestamp()
      WHERE gm_s02.class_feature_resources.last_rest_request_id
        IS DISTINCT FROM EXCLUDED.last_rest_request_id;

    UPDATE public.dnd_players
       SET character=jsonb_set(
         coalesce(character,'{}'::jsonb),'{classResources}',
         coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
           'fighter.superiority_dice',jsonb_build_object(
             'max',gm_s02.fighter_battle_master_dice_count_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
             'current',gm_s02.fighter_battle_master_dice_count_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
             'recharge','short_or_long_rest',
             'die','d'||gm_s02.fighter_battle_master_die_sides_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet))
           )
         ),true
       )
     WHERE id=v_member AND room_id=v_room.id AND role='player';

    UPDATE gm_s02.bindings
       SET approved_sheet=jsonb_set(
         coalesce(approved_sheet,'{}'::jsonb),'{classResources}',
         coalesce(approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object(
           'fighter.superiority_dice',jsonb_build_object(
             'max',gm_s02.fighter_battle_master_dice_count_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
             'current',gm_s02.fighter_battle_master_dice_count_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
             'recharge','short_or_long_rest',
             'die','d'||gm_s02.fighter_battle_master_die_sides_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet))
           )
         ),true
       )
     WHERE room_id=v_room.id AND member_id=v_member
       AND user_id=v_user AND revision=v_binding.revision
       AND approved_revision=v_binding.approved_revision;
  END IF;
$new$;

  IF v_class NOT IN ('fighter','savasci') THEN
    RETURN v_rest_result;
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
$old$;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_REST_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_fighter_battle_master_rest_2014$;

NOTIFY pgrst,'reload schema';
COMMIT;

        THEN (p_sheet->'classLevels'->>'fighter')::integer ELSE 0 END,
      CASE WHEN coalesce(p_sheet->'classLevels'->>'savasci','') ~ '^[0-9]{1,2}
    FOR v_entry IN SELECT value FROM jsonb_array_elements(p_sheet->'classLevels')
    LOOP
      v_class:=translate(lower(btrim(coalesce(
        v_entry->>'class',v_entry->>'classId',v_entry->>'class_id',v_entry->>'name',''
      ))),'çğıöşü','cgiosu');
      IF v_class IN ('fighter','savasci')
         AND coalesce(v_entry->>'level','') ~ '^[0-9]{1,2}$' THEN
        v_level:=greatest(v_level,(v_entry->>'level')::integer);
      END IF;
    END LOOP;
    RETURN least(v_level,20);
  END IF;

  v_class:=translate(lower(btrim(coalesce(p_sheet->>'class',''))),'çğıöşü','cgiosu');
  IF v_class NOT IN ('fighter','savasci')
     OR coalesce(p_sheet->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN 0;
  END IF;
  v_level:=(p_sheet->>'level')::integer;
  RETURN CASE WHEN v_level BETWEEN 1 AND 20 THEN v_level ELSE 0 END;
END;
$fn$;
ALTER FUNCTION gm_s02.fighter_battle_master_level_2014(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_battle_master_level_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.fighter_battle_master_is_2014(p_sheet jsonb)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT translate(lower(btrim(coalesce(
    p_sheet #>> '{classProgressionV1,classes,fighter,subclass}',
    p_sheet #>> '{subclasses,fighter,name}',
    p_sheet #>> '{subclasses,fighter,id}',
    p_sheet #>> '{subclasses,fighter,shortName}',
    p_sheet #>> '{classChoices,fighter,subclass,name}',
    p_sheet #>> '{classChoices,fighter,subclass,id}',
    p_sheet #>> '{classChoices,fighter,subclass,shortName}',
    p_sheet #>> '{classChoices,fighter,subclass}',
    p_sheet #>> '{classChoices,fighter,subclassName}',
    CASE WHEN translate(lower(btrim(coalesce(p_sheet->>'class',''))),'çğıöşü','cgiosu')
      IN ('fighter','savasci') THEN coalesce(p_sheet->>'subclass',p_sheet->>'subclassName','')
      ELSE '' END,
    ''
  ))),'çğıöşü','cgiosu') IN ('savas ustadi','battle master','battlemaster')
$fn$;
ALTER FUNCTION gm_s02.fighter_battle_master_is_2014(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_battle_master_is_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.fighter_battle_master_maneuver_count_2014(p_level integer)
RETURNS integer
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT CASE WHEN p_level>=15 THEN 9 WHEN p_level>=10 THEN 7
              WHEN p_level>=7 THEN 5 WHEN p_level>=3 THEN 3 ELSE 0 END
$fn$;
ALTER FUNCTION gm_s02.fighter_battle_master_maneuver_count_2014(integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_battle_master_maneuver_count_2014(integer)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.fighter_battle_master_dice_count_2014(p_level integer)
RETURNS integer
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT CASE WHEN p_level>=15 THEN 6 WHEN p_level>=7 THEN 5
              WHEN p_level>=3 THEN 4 ELSE 0 END
$fn$;
ALTER FUNCTION gm_s02.fighter_battle_master_dice_count_2014(integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_battle_master_dice_count_2014(integer)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.fighter_battle_master_die_sides_2014(p_level integer)
RETURNS integer
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT CASE WHEN p_level>=18 THEN 12 WHEN p_level>=10 THEN 10
              WHEN p_level>=3 THEN 8 ELSE 0 END
$fn$;
ALTER FUNCTION gm_s02.fighter_battle_master_die_sides_2014(integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_battle_master_die_sides_2014(integer)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_battle_master_rally_v1(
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
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_existing gm_s02.fighter_battle_master_maneuver_receipts_2014%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_character jsonb;
  v_maneuvers jsonb;
  v_fighter_level integer;
  v_maneuver_count integer;
  v_maximum integer;
  v_remaining integer;
  v_sides integer;
  v_charisma integer;
  v_charisma_modifier integer;
  v_roll integer;
  v_temporary_hp integer;
  v_new_revision bigint;
  v_command_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_owner_request_id uuid:=gen_random_uuid();
  v_effects jsonb;
  v_old_role text;
  v_combat_result jsonb;
  v_request_digest text;
  v_idempotency_key text;
  v_resource_state jsonb;
  v_result jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR auth.uid() IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL
     OR p_expected_encounter_revision IS NULL OR p_expected_encounter_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_REQUEST_INVALID');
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

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_s02:fighter-battle-master-rally:'||v_room.id::text||':'||v_member::text||':'||p_request_id::text,0));

  v_request_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
    'feature','fighter_battle_master_rally_2014',
    'request_id',p_request_id,
    'expected_encounter_revision',p_expected_encounter_revision,
    'expected_turn_revision',p_expected_turn_revision
  )::text,'UTF8')),'hex');
  SELECT * INTO v_existing
    FROM gm_s02.fighter_battle_master_maneuver_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>v_request_digest
       OR v_existing.maneuver_id<>'rally' THEN
      RETURN jsonb_build_object('status','conflict',
        'error_code','S02_FIGHTER_BATTLE_MASTER_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_existing.result||jsonb_build_object('status','duplicate','idempotent_replay',true);
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_FIGHTER_BATTLE_MASTER_APPROVED_SHEET_REQUIRED');
  END IF;

  v_fighter_level:=gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet);
  IF v_fighter_level<3 OR NOT gm_s02.fighter_battle_master_is_2014(v_binding.approved_sheet) THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_SUBCLASS_REQUIRED');
  END IF;

  v_maneuvers:=v_binding.approved_sheet #> '{classChoices,fighter,maneuvers}';
  v_maneuver_count:=gm_s02.fighter_battle_master_maneuver_count_2014(v_fighter_level);
  IF jsonb_typeof(v_maneuvers) IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_MANEUVERS_NOT_CONFIGURED',
      'required_maneuvers',v_maneuver_count);
  END IF;
  IF jsonb_array_length(v_maneuvers)<>v_maneuver_count
     OR (SELECT count(DISTINCT value) FROM jsonb_array_elements_text(v_maneuvers))<>v_maneuver_count
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements_text(v_maneuvers) m(value)
        WHERE m.value NOT IN (
          'commanders_strike','disarming_attack','distracting_strike','evasive_footwork',
          'feinting_attack','goading_attack','lunging_attack','maneuvering_attack',
          'menacing_attack','parry','precision_attack','pushing_attack','rally',
          'riposte','sweeping_attack','trip_attack'
        )
     ) THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_MANEUVERS_NOT_CONFIGURED',
      'required_maneuvers',v_maneuver_count);
  END IF;
  IF NOT (v_maneuvers ? 'rally') THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_RALLY_NOT_LEARNED');
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;
  IF v_encounter.revision IS DISTINCT FROM p_expected_encounter_revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_FIGHTER_BATTLE_MASTER_ENCOUNTER_REVISION_CHANGED',
      'current_encounter_revision',v_encounter.revision);
  END IF;
  IF coalesce(v_encounter.initiative_state->>'current_actor_id',
       v_encounter.initiative_state->'order'
         ->greatest(coalesce(nullif(v_encounter.initiative_state->>'turn_index','')::integer,0),0)
         ->>'actor_id') IS DISTINCT FROM v_member::text THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_NOT_CURRENT_TURN');
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   FOR UPDATE;
  IF NOT FOUND OR v_turn.actor_id IS DISTINCT FROM v_member::text
     OR v_turn.turn_id IS NULL
     OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_FIGHTER_BATTLE_MASTER_TURN_REVISION_CHANGED');
  END IF;
  IF v_turn.bonus_action_used THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_BONUS_ACTION_SPENT');
  END IF;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  IF NOT FOUND OR v_actor.source_revision IS DISTINCT FROM v_binding.revision
     OR v_actor.hit_points<=0
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_actor.conditions)='array' THEN v_actor.conditions ELSE '[]'::jsonb END) c(value)
        WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
     ) THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_ACTOR_CANNOT_ACT');
  END IF;

  v_maximum:=gm_s02.fighter_battle_master_dice_count_2014(v_fighter_level);
  v_sides:=gm_s02.fighter_battle_master_die_sides_2014(v_fighter_level);
  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='fighter_superiority_dice'
   FOR UPDATE;
  IF NOT FOUND THEN
    INSERT INTO gm_s02.class_feature_resources(
      room_id,member_id,feature_key,maximum_uses,uses_remaining,
      reset_kind,source_revision
    ) VALUES (
      v_room.id,v_member,'fighter_superiority_dice',v_maximum,v_maximum,
      'short_or_long_rest',v_binding.revision
    ) RETURNING * INTO v_resource;
  ELSE
    v_remaining:=least(v_maximum,v_resource.uses_remaining);
    UPDATE gm_s02.class_feature_resources
       SET maximum_uses=v_maximum,uses_remaining=v_remaining,
           reset_kind='short_or_long_rest',source_revision=v_binding.revision,
           updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND member_id=v_member
       AND feature_key='fighter_superiority_dice'
     RETURNING * INTO v_resource;
  END IF;
  v_remaining:=v_resource.uses_remaining;
  IF v_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_NO_SUPERIORITY_DICE',
      'maximum_uses',v_maximum,'uses_remaining',v_remaining);
  END IF;

  v_charisma:=coalesce(
    nullif(v_binding.approved_sheet->'abilityScores'->>'cha','')::integer,
    nullif(v_binding.approved_sheet->'abilityScores'->>'charisma','')::integer,
    nullif(v_binding.approved_sheet->>'cha','')::integer,10
  );
  IF v_charisma NOT BETWEEN 1 AND 30 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_CHARISMA_INVALID');
  END IF;
  v_charisma_modifier:=floor((v_charisma-10)::numeric/2)::integer;
  v_roll:=1+floor(random()*v_sides)::integer;
  v_temporary_hp:=greatest(0,v_roll+v_charisma_modifier);

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','temporary_hp',
    'target_actor_id',v_member::text,
    'source_actor_id',v_member::text,
    'amount',v_temporary_hp
  ));
  v_idempotency_key:='fighter-battle-master-rally:'||p_request_id::text;
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_combat_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_owner_request_id,
    v_idempotency_key,v_request_digest,v_effects
  );
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_combat_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_COMBAT_OWNER_FAILED: %',v_combat_result;
  END IF;
  v_new_revision:=coalesce(nullif(v_combat_result->>'resulting_revision','')::bigint,v_encounter.revision+1);

  UPDATE gm_combat.turn_economy
     SET bonus_action_used=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND turn_id=v_turn.turn_id
     AND revision=p_expected_turn_revision AND bonus_action_used=false;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_BONUS_ACTION_ATOMICITY_FAILED';
  END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='fighter_superiority_dice';

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND OR v_player.character IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_PLAYER_CHARACTER_MISSING';
  END IF;
  v_character:=v_player.character;
  v_resource_state:=jsonb_build_object(
    'max',v_maximum,'current',v_remaining-1,'recharge','short_or_long_rest',
    'die','d'||v_sides
  );
  v_character:=jsonb_set(
    v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)
      ||jsonb_build_object('fighter.superiority_dice',v_resource_state),true
  );
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';

  UPDATE gm_s02.bindings
     SET approved_sheet=v_character||jsonb_build_object(
       's02SkillRanks',coalesce(v_binding.approved_sheet->'s02SkillRanks','{}'::jsonb)
     )
   WHERE room_id=v_room.id AND member_id=v_member
     AND user_id=v_user AND revision=v_binding.revision
     AND approved_revision=v_binding.approved_revision;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),
       '{fighter_superiority_dice}',v_resource_state,true),
       state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_result:=jsonb_build_object(
    'status','committed','maneuver_id','rally','maneuver_name','Toparla',
    'superiority_die','d'||v_sides,'roll',v_roll,
    'charisma_modifier',v_charisma_modifier,
    'temporary_hp_amount',v_temporary_hp,
    'temporary_hp_before',v_actor.temporary_hit_points,
    'temporary_hp_after',greatest(v_actor.temporary_hit_points,v_temporary_hp),
    'uses_remaining',v_remaining-1,'maximum_uses',v_maximum,
    'bonus_action_used',true,'encounter_revision',v_new_revision,
    'combat_owner',v_combat_result
  );
  INSERT INTO gm_s02.fighter_battle_master_maneuver_receipts_2014(
    room_id,member_id,encounter_id,turn_id,request_id,request_digest,maneuver_id,result
  ) VALUES (
    v_room.id,v_member,v_encounter.encounter_id,v_turn.turn_id,
    p_request_id,v_request_digest,'rally',v_result
  );
  RETURN v_result;
END;
$fn$;
ALTER FUNCTION public.s02_fighter_battle_master_rally_v1(text,text,uuid,bigint,bigint) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_battle_master_rally_v1(text,text,uuid,bigint,bigint)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_fighter_battle_master_rally_v1(text,text,uuid,bigint,bigint)
  TO authenticated;

-- Keep the Superiority Dice ledger in step with the unanimous short/long rest.
DO $patch_fighter_battle_master_rest_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_apply_class_feature_rest_v1(text,text,text)'::regprocedure),
    E'\r',''
  );

  v_old:=$old$
  IF v_class NOT IN ('fighter','savasci') THEN
    RETURN v_rest_result;
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
$old$;
  v_new:=$new$
  IF gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)>=3
     AND gm_s02.fighter_battle_master_is_2014(v_binding.approved_sheet) THEN
    INSERT INTO gm_s02.class_feature_resources(
      room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,
      source_revision,last_rest_request_id
    ) VALUES (
      v_room.id,v_member,'fighter_superiority_dice',
      gm_s02.fighter_battle_master_dice_count_2014(
        gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
      gm_s02.fighter_battle_master_dice_count_2014(
        gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
      'short_or_long_rest',v_binding.revision,p_request_id
    )
    ON CONFLICT(room_id,member_id,feature_key) DO UPDATE
      SET maximum_uses=EXCLUDED.maximum_uses,uses_remaining=EXCLUDED.uses_remaining,
          reset_kind='short_or_long_rest',source_revision=EXCLUDED.source_revision,
          last_rest_request_id=EXCLUDED.last_rest_request_id,updated_at=clock_timestamp()
      WHERE gm_s02.class_feature_resources.last_rest_request_id
        IS DISTINCT FROM EXCLUDED.last_rest_request_id;

    UPDATE public.dnd_players
       SET character=jsonb_set(
         coalesce(character,'{}'::jsonb),'{classResources}',
         coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
           'fighter.superiority_dice',jsonb_build_object(
             'max',gm_s02.fighter_battle_master_dice_count_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
             'current',gm_s02.fighter_battle_master_dice_count_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
             'recharge','short_or_long_rest',
             'die','d'||gm_s02.fighter_battle_master_die_sides_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet))
           )
         ),true
       )
     WHERE id=v_member AND room_id=v_room.id AND role='player';

    UPDATE gm_s02.bindings
       SET approved_sheet=jsonb_set(
         coalesce(approved_sheet,'{}'::jsonb),'{classResources}',
         coalesce(approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object(
           'fighter.superiority_dice',jsonb_build_object(
             'max',gm_s02.fighter_battle_master_dice_count_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
             'current',gm_s02.fighter_battle_master_dice_count_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
             'recharge','short_or_long_rest',
             'die','d'||gm_s02.fighter_battle_master_die_sides_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet))
           )
         ),true
       )
     WHERE room_id=v_room.id AND member_id=v_member
       AND user_id=v_user AND revision=v_binding.revision
       AND approved_revision=v_binding.approved_revision;
  END IF;
$new$;

  IF v_class NOT IN ('fighter','savasci') THEN
    RETURN v_rest_result;
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
$old$;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_REST_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_fighter_battle_master_rest_2014$;

NOTIFY pgrst,'reload schema';
COMMIT;

        THEN (p_sheet->'classLevels'->>'savasci')::integer ELSE 0 END
    );
    IF v_level>0 THEN RETURN least(v_level,20); END IF;
    RETURN 0;
  ELSIF jsonb_typeof(p_sheet->'classLevels')='array' THEN
    FOR v_entry IN SELECT value FROM jsonb_array_elements(p_sheet->'classLevels')
    LOOP
      v_class:=translate(lower(btrim(coalesce(
        v_entry->>'class',v_entry->>'classId',v_entry->>'class_id',v_entry->>'name',''
      ))),'çğıöşü','cgiosu');
      IF v_class IN ('fighter','savasci')
         AND coalesce(v_entry->>'level','') ~ '^[0-9]{1,2}$' THEN
        v_level:=greatest(v_level,(v_entry->>'level')::integer);
      END IF;
    END LOOP;
    RETURN least(v_level,20);
  END IF;

  v_class:=translate(lower(btrim(coalesce(p_sheet->>'class',''))),'çğıöşü','cgiosu');
  IF v_class NOT IN ('fighter','savasci')
     OR coalesce(p_sheet->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN 0;
  END IF;
  v_level:=(p_sheet->>'level')::integer;
  RETURN CASE WHEN v_level BETWEEN 1 AND 20 THEN v_level ELSE 0 END;
END;
$fn$;
ALTER FUNCTION gm_s02.fighter_battle_master_level_2014(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_battle_master_level_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.fighter_battle_master_is_2014(p_sheet jsonb)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT translate(lower(btrim(coalesce(
    p_sheet #>> '{classProgressionV1,classes,fighter,subclass}',
    p_sheet #>> '{subclasses,fighter,name}',
    p_sheet #>> '{subclasses,fighter,id}',
    p_sheet #>> '{subclasses,fighter,shortName}',
    p_sheet #>> '{classChoices,fighter,subclass,name}',
    p_sheet #>> '{classChoices,fighter,subclass,id}',
    p_sheet #>> '{classChoices,fighter,subclass,shortName}',
    p_sheet #>> '{classChoices,fighter,subclass}',
    p_sheet #>> '{classChoices,fighter,subclassName}',
    CASE WHEN translate(lower(btrim(coalesce(p_sheet->>'class',''))),'çğıöşü','cgiosu')
      IN ('fighter','savasci') THEN coalesce(p_sheet->>'subclass',p_sheet->>'subclassName','')
      ELSE '' END,
    ''
  ))),'çğıöşü','cgiosu') IN ('savas ustadi','battle master','battlemaster')
$fn$;
ALTER FUNCTION gm_s02.fighter_battle_master_is_2014(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_battle_master_is_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.fighter_battle_master_maneuver_count_2014(p_level integer)
RETURNS integer
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT CASE WHEN p_level>=15 THEN 9 WHEN p_level>=10 THEN 7
              WHEN p_level>=7 THEN 5 WHEN p_level>=3 THEN 3 ELSE 0 END
$fn$;
ALTER FUNCTION gm_s02.fighter_battle_master_maneuver_count_2014(integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_battle_master_maneuver_count_2014(integer)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.fighter_battle_master_dice_count_2014(p_level integer)
RETURNS integer
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT CASE WHEN p_level>=15 THEN 6 WHEN p_level>=7 THEN 5
              WHEN p_level>=3 THEN 4 ELSE 0 END
$fn$;
ALTER FUNCTION gm_s02.fighter_battle_master_dice_count_2014(integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_battle_master_dice_count_2014(integer)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.fighter_battle_master_die_sides_2014(p_level integer)
RETURNS integer
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT CASE WHEN p_level>=18 THEN 12 WHEN p_level>=10 THEN 10
              WHEN p_level>=3 THEN 8 ELSE 0 END
$fn$;
ALTER FUNCTION gm_s02.fighter_battle_master_die_sides_2014(integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_battle_master_die_sides_2014(integer)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_battle_master_rally_v1(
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
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_existing gm_s02.fighter_battle_master_maneuver_receipts_2014%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_character jsonb;
  v_maneuvers jsonb;
  v_fighter_level integer;
  v_maneuver_count integer;
  v_maximum integer;
  v_remaining integer;
  v_sides integer;
  v_charisma integer;
  v_charisma_modifier integer;
  v_roll integer;
  v_temporary_hp integer;
  v_new_revision bigint;
  v_command_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_owner_request_id uuid:=gen_random_uuid();
  v_effects jsonb;
  v_old_role text;
  v_combat_result jsonb;
  v_request_digest text;
  v_idempotency_key text;
  v_resource_state jsonb;
  v_result jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR auth.uid() IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL
     OR p_expected_encounter_revision IS NULL OR p_expected_encounter_revision<1
     OR p_expected_turn_revision IS NULL OR p_expected_turn_revision<1 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_REQUEST_INVALID');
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

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_s02:fighter-battle-master-rally:'||v_room.id::text||':'||v_member::text||':'||p_request_id::text,0));

  v_request_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
    'feature','fighter_battle_master_rally_2014',
    'request_id',p_request_id,
    'expected_encounter_revision',p_expected_encounter_revision,
    'expected_turn_revision',p_expected_turn_revision
  )::text,'UTF8')),'hex');
  SELECT * INTO v_existing
    FROM gm_s02.fighter_battle_master_maneuver_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>v_request_digest
       OR v_existing.maneuver_id<>'rally' THEN
      RETURN jsonb_build_object('status','conflict',
        'error_code','S02_FIGHTER_BATTLE_MASTER_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_existing.result||jsonb_build_object('status','duplicate','idempotent_replay',true);
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_FIGHTER_BATTLE_MASTER_APPROVED_SHEET_REQUIRED');
  END IF;

  v_fighter_level:=gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet);
  IF v_fighter_level<3 OR NOT gm_s02.fighter_battle_master_is_2014(v_binding.approved_sheet) THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_SUBCLASS_REQUIRED');
  END IF;

  v_maneuvers:=v_binding.approved_sheet #> '{classChoices,fighter,maneuvers}';
  v_maneuver_count:=gm_s02.fighter_battle_master_maneuver_count_2014(v_fighter_level);
  IF jsonb_typeof(v_maneuvers) IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_MANEUVERS_NOT_CONFIGURED',
      'required_maneuvers',v_maneuver_count);
  END IF;
  IF jsonb_array_length(v_maneuvers)<>v_maneuver_count
     OR (SELECT count(DISTINCT value) FROM jsonb_array_elements_text(v_maneuvers))<>v_maneuver_count
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements_text(v_maneuvers) m(value)
        WHERE m.value NOT IN (
          'commanders_strike','disarming_attack','distracting_strike','evasive_footwork',
          'feinting_attack','goading_attack','lunging_attack','maneuvering_attack',
          'menacing_attack','parry','precision_attack','pushing_attack','rally',
          'riposte','sweeping_attack','trip_attack'
        )
     ) THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_MANEUVERS_NOT_CONFIGURED',
      'required_maneuvers',v_maneuver_count);
  END IF;
  IF NOT (v_maneuvers ? 'rally') THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_RALLY_NOT_LEARNED');
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;
  IF v_encounter.revision IS DISTINCT FROM p_expected_encounter_revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_FIGHTER_BATTLE_MASTER_ENCOUNTER_REVISION_CHANGED',
      'current_encounter_revision',v_encounter.revision);
  END IF;
  IF coalesce(v_encounter.initiative_state->>'current_actor_id',
       v_encounter.initiative_state->'order'
         ->greatest(coalesce(nullif(v_encounter.initiative_state->>'turn_index','')::integer,0),0)
         ->>'actor_id') IS DISTINCT FROM v_member::text THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_NOT_CURRENT_TURN');
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   FOR UPDATE;
  IF NOT FOUND OR v_turn.actor_id IS DISTINCT FROM v_member::text
     OR v_turn.turn_id IS NULL
     OR v_turn.revision IS DISTINCT FROM p_expected_turn_revision THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_FIGHTER_BATTLE_MASTER_TURN_REVISION_CHANGED');
  END IF;
  IF v_turn.bonus_action_used THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_BONUS_ACTION_SPENT');
  END IF;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  IF NOT FOUND OR v_actor.source_revision IS DISTINCT FROM v_binding.revision
     OR v_actor.hit_points<=0
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_actor.conditions)='array' THEN v_actor.conditions ELSE '[]'::jsonb END) c(value)
        WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
     ) THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_ACTOR_CANNOT_ACT');
  END IF;

  v_maximum:=gm_s02.fighter_battle_master_dice_count_2014(v_fighter_level);
  v_sides:=gm_s02.fighter_battle_master_die_sides_2014(v_fighter_level);
  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='fighter_superiority_dice'
   FOR UPDATE;
  IF NOT FOUND THEN
    INSERT INTO gm_s02.class_feature_resources(
      room_id,member_id,feature_key,maximum_uses,uses_remaining,
      reset_kind,source_revision
    ) VALUES (
      v_room.id,v_member,'fighter_superiority_dice',v_maximum,v_maximum,
      'short_or_long_rest',v_binding.revision
    ) RETURNING * INTO v_resource;
  ELSE
    v_remaining:=least(v_maximum,v_resource.uses_remaining);
    UPDATE gm_s02.class_feature_resources
       SET maximum_uses=v_maximum,uses_remaining=v_remaining,
           reset_kind='short_or_long_rest',source_revision=v_binding.revision,
           updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND member_id=v_member
       AND feature_key='fighter_superiority_dice'
     RETURNING * INTO v_resource;
  END IF;
  v_remaining:=v_resource.uses_remaining;
  IF v_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_NO_SUPERIORITY_DICE',
      'maximum_uses',v_maximum,'uses_remaining',v_remaining);
  END IF;

  v_charisma:=coalesce(
    nullif(v_binding.approved_sheet->'abilityScores'->>'cha','')::integer,
    nullif(v_binding.approved_sheet->'abilityScores'->>'charisma','')::integer,
    nullif(v_binding.approved_sheet->>'cha','')::integer,10
  );
  IF v_charisma NOT BETWEEN 1 AND 30 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_FIGHTER_BATTLE_MASTER_CHARISMA_INVALID');
  END IF;
  v_charisma_modifier:=floor((v_charisma-10)::numeric/2)::integer;
  v_roll:=1+floor(random()*v_sides)::integer;
  v_temporary_hp:=greatest(0,v_roll+v_charisma_modifier);

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','temporary_hp',
    'target_actor_id',v_member::text,
    'source_actor_id',v_member::text,
    'amount',v_temporary_hp
  ));
  v_idempotency_key:='fighter-battle-master-rally:'||p_request_id::text;
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_combat_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_encounter.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_owner_request_id,
    v_idempotency_key,v_request_digest,v_effects
  );
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_combat_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_COMBAT_OWNER_FAILED: %',v_combat_result;
  END IF;
  v_new_revision:=coalesce(nullif(v_combat_result->>'resulting_revision','')::bigint,v_encounter.revision+1);

  UPDATE gm_combat.turn_economy
     SET bonus_action_used=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND turn_id=v_turn.turn_id
     AND revision=p_expected_turn_revision AND bonus_action_used=false;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_BONUS_ACTION_ATOMICITY_FAILED';
  END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='fighter_superiority_dice';

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND OR v_player.character IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_PLAYER_CHARACTER_MISSING';
  END IF;
  v_character:=v_player.character;
  v_resource_state:=jsonb_build_object(
    'max',v_maximum,'current',v_remaining-1,'recharge','short_or_long_rest',
    'die','d'||v_sides
  );
  v_character:=jsonb_set(
    v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)
      ||jsonb_build_object('fighter.superiority_dice',v_resource_state),true
  );
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';

  UPDATE gm_s02.bindings
     SET approved_sheet=v_character||jsonb_build_object(
       's02SkillRanks',coalesce(v_binding.approved_sheet->'s02SkillRanks','{}'::jsonb)
     )
   WHERE room_id=v_room.id AND member_id=v_member
     AND user_id=v_user AND revision=v_binding.revision
     AND approved_revision=v_binding.approved_revision;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),
       '{fighter_superiority_dice}',v_resource_state,true),
       state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_result:=jsonb_build_object(
    'status','committed','maneuver_id','rally','maneuver_name','Toparla',
    'superiority_die','d'||v_sides,'roll',v_roll,
    'charisma_modifier',v_charisma_modifier,
    'temporary_hp_amount',v_temporary_hp,
    'temporary_hp_before',v_actor.temporary_hit_points,
    'temporary_hp_after',greatest(v_actor.temporary_hit_points,v_temporary_hp),
    'uses_remaining',v_remaining-1,'maximum_uses',v_maximum,
    'bonus_action_used',true,'encounter_revision',v_new_revision,
    'combat_owner',v_combat_result
  );
  INSERT INTO gm_s02.fighter_battle_master_maneuver_receipts_2014(
    room_id,member_id,encounter_id,turn_id,request_id,request_digest,maneuver_id,result
  ) VALUES (
    v_room.id,v_member,v_encounter.encounter_id,v_turn.turn_id,
    p_request_id,v_request_digest,'rally',v_result
  );
  RETURN v_result;
END;
$fn$;
ALTER FUNCTION public.s02_fighter_battle_master_rally_v1(text,text,uuid,bigint,bigint) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_battle_master_rally_v1(text,text,uuid,bigint,bigint)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_fighter_battle_master_rally_v1(text,text,uuid,bigint,bigint)
  TO authenticated;

-- Keep the Superiority Dice ledger in step with the unanimous short/long rest.
DO $patch_fighter_battle_master_rest_2014$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_apply_class_feature_rest_v1(text,text,text)'::regprocedure),
    E'\r',''
  );

  v_old:=$old$
  IF v_class NOT IN ('fighter','savasci') THEN
    RETURN v_rest_result;
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
$old$;
  v_new:=$new$
  IF gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)>=3
     AND gm_s02.fighter_battle_master_is_2014(v_binding.approved_sheet) THEN
    INSERT INTO gm_s02.class_feature_resources(
      room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,
      source_revision,last_rest_request_id
    ) VALUES (
      v_room.id,v_member,'fighter_superiority_dice',
      gm_s02.fighter_battle_master_dice_count_2014(
        gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
      gm_s02.fighter_battle_master_dice_count_2014(
        gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
      'short_or_long_rest',v_binding.revision,p_request_id
    )
    ON CONFLICT(room_id,member_id,feature_key) DO UPDATE
      SET maximum_uses=EXCLUDED.maximum_uses,uses_remaining=EXCLUDED.uses_remaining,
          reset_kind='short_or_long_rest',source_revision=EXCLUDED.source_revision,
          last_rest_request_id=EXCLUDED.last_rest_request_id,updated_at=clock_timestamp()
      WHERE gm_s02.class_feature_resources.last_rest_request_id
        IS DISTINCT FROM EXCLUDED.last_rest_request_id;

    UPDATE public.dnd_players
       SET character=jsonb_set(
         coalesce(character,'{}'::jsonb),'{classResources}',
         coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
           'fighter.superiority_dice',jsonb_build_object(
             'max',gm_s02.fighter_battle_master_dice_count_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
             'current',gm_s02.fighter_battle_master_dice_count_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
             'recharge','short_or_long_rest',
             'die','d'||gm_s02.fighter_battle_master_die_sides_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet))
           )
         ),true
       )
     WHERE id=v_member AND room_id=v_room.id AND role='player';

    UPDATE gm_s02.bindings
       SET approved_sheet=jsonb_set(
         coalesce(approved_sheet,'{}'::jsonb),'{classResources}',
         coalesce(approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object(
           'fighter.superiority_dice',jsonb_build_object(
             'max',gm_s02.fighter_battle_master_dice_count_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
             'current',gm_s02.fighter_battle_master_dice_count_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet)),
             'recharge','short_or_long_rest',
             'die','d'||gm_s02.fighter_battle_master_die_sides_2014(
               gm_s02.fighter_battle_master_level_2014(v_binding.approved_sheet))
           )
         ),true
       )
     WHERE room_id=v_room.id AND member_id=v_member
       AND user_id=v_user AND revision=v_binding.revision
       AND approved_revision=v_binding.approved_revision;
  END IF;
$new$;

  IF v_class NOT IN ('fighter','savasci') THEN
    RETURN v_rest_result;
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
$old$;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_BATTLE_MASTER_REST_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_fighter_battle_master_rest_2014$;

NOTIFY pgrst,'reload schema';
COMMIT;
