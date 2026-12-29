-- D&D 5e 2014 Barbarian Rage: signed S-02 receipt, atomic Combat Owner spend,
-- damage bonus/resistance, long-rest resource reset and 1-minute lifecycle.
BEGIN;

ALTER TABLE gm_s02.class_feature_resources
  DROP CONSTRAINT IF EXISTS class_feature_resources_feature_key_check;
ALTER TABLE gm_s02.class_feature_resources
  ADD CONSTRAINT class_feature_resources_feature_key_check
  CHECK (feature_key IN ('second_wind','barbarian_rage'));

ALTER TABLE gm_s02.class_feature_resources
  DROP CONSTRAINT IF EXISTS class_feature_resources_maximum_uses_check;
ALTER TABLE gm_s02.class_feature_resources
  ADD CONSTRAINT class_feature_resources_maximum_uses_check
  CHECK (maximum_uses BETWEEN 0 AND 6);

ALTER TABLE gm_s02.class_feature_resources
  DROP CONSTRAINT IF EXISTS class_feature_resources_reset_kind_check;
ALTER TABLE gm_s02.class_feature_resources
  ADD CONSTRAINT class_feature_resources_reset_kind_check
  CHECK (reset_kind IN ('short_or_long_rest','long_rest'));

CREATE TABLE gm_s02.barbarian_rage_receipts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  user_id uuid NOT NULL,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  turn_id uuid NOT NULL,
  turn_no integer NOT NULL,
  encounter_revision bigint NOT NULL CHECK (encounter_revision>=1),
  sheet_revision bigint NOT NULL CHECK (sheet_revision>=0),
  action text NOT NULL CHECK (action IN ('start','end')),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  applied_at timestamptz,
  apply_operation_id uuid,
  apply_result jsonb,
  CONSTRAINT gm_s02_barbarian_rage_one_receipt_per_turn_uq
    UNIQUE (room_id,member_id,encounter_id,turn_id)
);
ALTER TABLE gm_s02.barbarian_rage_receipts OWNER TO postgres;
ALTER TABLE gm_s02.barbarian_rage_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.barbarian_rage_receipts FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.barbarian_rage_uses_2014(p_level integer)
RETURNS integer
LANGUAGE sql IMMUTABLE PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT CASE
    WHEN p_level>=20 THEN 0
    WHEN p_level>=17 THEN 6
    WHEN p_level>=12 THEN 5
    WHEN p_level>=6 THEN 4
    WHEN p_level>=3 THEN 3
    ELSE 2
  END
$fn$;

CREATE OR REPLACE FUNCTION gm_s02.barbarian_rage_damage_2014(p_level integer)
RETURNS integer
LANGUAGE sql IMMUTABLE PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT CASE WHEN p_level>=16 THEN 4 WHEN p_level>=9 THEN 3 ELSE 2 END
$fn$;

CREATE OR REPLACE FUNCTION gm_s02.character_wears_heavy_armor_rage_2014(p_sheet jsonb)
RETURNS boolean
LANGUAGE sql IMMUTABLE PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(p_sheet #> '{inventoryState,items}')='array'
          THEN p_sheet #> '{inventoryState,items}' ELSE '[]'::jsonb END
      ) item(value)
     WHERE coalesce(item.value->>'equippedSlot','')='armor'
       AND lower(translate(coalesce(
         item.value #>> '{snapshot,armorType}',
         item.value->>'armorType',
         item.value #>> '{snapshot,type}',
         ''
       ),'çğıöşü','cgiosu')) IN ('heavy','agir','ha')
  )
$fn$;

CREATE OR REPLACE FUNCTION gm_s02.scene_actor_is_enemy_2014(
  p_room_id uuid,
  p_encounter_id uuid,
  p_actor_id text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene
AS $fn$
  SELECT coalesce((
    SELECT count(*)=1 AND bool_and(entity.value->>'kind'='enemy')
      FROM gm_scene.room_scenes scene
      CROSS JOIN LATERAL jsonb_array_elements(
        CASE WHEN jsonb_typeof(scene.scene_json->'entities')='array'
          THEN scene.scene_json->'entities' ELSE '[]'::jsonb END
      ) entity(value)
     WHERE scene.room_id=p_room_id
       AND scene.scene_json #>> '{meta,combatEncounterId}'=p_encounter_id::text
       AND entity.value->>'actorId'=p_actor_id
  ),false)
$fn$;

ALTER FUNCTION gm_s02.barbarian_rage_uses_2014(integer) OWNER TO postgres;
ALTER FUNCTION gm_s02.barbarian_rage_damage_2014(integer) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_wears_heavy_armor_rage_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.scene_actor_is_enemy_2014(uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.barbarian_rage_uses_2014(integer) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.barbarian_rage_damage_2014(integer) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_wears_heavy_armor_rage_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.scene_actor_is_enemy_2014(uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_roll_gm_barbarian_rage_v1(
  p_code text,
  p_invite text,
  p_action text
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
  v_existing gm_s02.barbarian_rage_receipts%ROWTYPE;
  v_level integer;
  v_max_uses integer;
  v_damage_bonus integer;
  v_active boolean;
  v_heavy_armor boolean;
  v_receipt_id uuid;
  v_result jsonb;
  v_message text;
BEGIN
  IF p_action IS NULL OR p_action NOT IN ('start','end') THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_ACTION_INVALID';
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
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_APPROVED_SHEET_REQUIRED';
  END IF;

  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('barbarian','barbar')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_CLASS_REQUIRED';
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_LEVEL_INVALID';
  END IF;
  v_max_uses:=gm_s02.barbarian_rage_uses_2014(v_level);
  v_damage_bonus:=gm_s02.barbarian_rage_damage_2014(v_level);
  v_heavy_armor:=gm_s02.character_wears_heavy_armor_rage_2014(v_binding.approved_sheet);

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
   ORDER BY updated_at DESC LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARBARIAN_RAGE_ACTIVE_V5_ENCOUNTER_REQUIRED'; END IF;
  IF v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM v_member::text THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_NOT_PLAYERS_TURN';
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter.encounter_id
     AND room_id=v_room.id AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARBARIAN_RAGE_TURN_ECONOMY_NOT_INITIALIZED'; END IF;

  SELECT * INTO v_existing
    FROM gm_s02.barbarian_rage_receipts
   WHERE room_id=v_room.id AND member_id=v_member
     AND encounter_id=v_encounter.encounter_id AND turn_id=v_turn.turn_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'status',CASE WHEN v_existing.applied_at IS NULL THEN 'ready' ELSE 'duplicate' END,
      'receipt_id',v_existing.id,'result',v_existing.result,
      'apply_result',v_existing.apply_result
    );
  END IF;

  IF v_turn.bonus_action_used THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_BONUS_ACTION_ALREADY_USED';
  END IF;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_CHARACTER_REVISION_CHANGED';
  END IF;
  IF v_actor.hit_points<=0 OR EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_actor.conditions)='array'
          THEN v_actor.conditions ELSE '[]'::jsonb END
      ) condition(value)
     WHERE lower(coalesce(condition.value->>'condition_id',
       condition.value->>'conditionId',condition.value #>> '{}'))
       IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
  ) THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_ACTOR_CANNOT_ACT';
  END IF;

  v_active:=coalesce((v_actor.resource_snapshot #>> '{barbarian_rage,active}')::boolean,false);
  IF p_action='start' AND v_active THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_ALREADY_ACTIVE';
  ELSIF p_action='end' AND NOT v_active THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_NOT_ACTIVE';
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
  ) VALUES (
    v_room.id,v_member,'barbarian_rage',v_max_uses,v_max_uses,'long_rest',v_binding.revision
  )
  ON CONFLICT (room_id,member_id,feature_key) DO NOTHING;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='barbarian_rage'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_max_uses
     OR v_resource.reset_kind IS DISTINCT FROM 'long_rest' THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_RESOURCE_REVISION_INVALID';
  END IF;
  IF p_action='start' AND v_max_uses>0 AND v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARBARIAN_RAGE_NO_USES_REMAINING';
  END IF;

  v_receipt_id:=gen_random_uuid();
  v_result:=jsonb_build_object(
    'roll_kind','class_feature',
    'feature_key','barbarian_rage',
    'feature_name','Öfke',
    'action',p_action,
    'class_level',v_level,
    'maximum_uses',v_max_uses,
    'uses_remaining',v_resource.uses_remaining,
    'damage_bonus',v_damage_bonus,
    'heavy_armor_worn',v_heavy_armor,
    'benefits_active',NOT v_heavy_armor,
    'encounter_id',v_encounter.encounter_id,
    'encounter_revision',v_encounter.revision,
    'turn_id',v_turn.turn_id,
    'turn_no',v_room.turn_no,
    'round_no',v_turn.round_no,
    'sheet_revision',v_binding.revision,
    'target_actor_id',v_member::text
  );

  INSERT INTO gm_s02.barbarian_rage_receipts(
    id,room_id,member_id,user_id,encounter_id,turn_id,turn_no,
    encounter_revision,sheet_revision,action,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_user,v_encounter.encounter_id,v_turn.turn_id,
    v_room.turn_no,v_encounter.revision,v_binding.revision,p_action,v_result
  );

  v_message:=CASE WHEN p_action='start'
    THEN format('Öfke başladı · Kullanım %s · Kuvvet yakın dövüş hasar bonusu +%s%s',
      CASE WHEN v_max_uses=0 THEN 'Sınırsız' ELSE (v_resource.uses_remaining::text||' kullanım kaldı') END,
      v_damage_bonus,
      CASE WHEN v_heavy_armor THEN ' · Ağır zırh nedeniyle temel faydalar uygulanmaz' ELSE '' END)
    ELSE 'Öfke bonus eylemle erken bitirildi.' END;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message,'party');

  RETURN jsonb_build_object('status','ready','receipt_id',v_receipt_id,'result',v_result);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.gm_v5_apply_s02_barbarian_rage_receipt_v1(
  p_room_id uuid,
  p_world_id uuid,
  p_campaign_id uuid,
  p_encounter_id uuid,
  p_expected_revision bigint,
  p_user_id uuid,
  p_member_id uuid,
  p_command_id uuid,
  p_operation_id uuid,
  p_request_id uuid,
  p_idempotency_key text,
  p_request_digest text,
  p_receipt_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_receipt gm_s02.barbarian_rage_receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_owner gm_combat.owner_command_receipts%ROWTYPE;
  v_action text;
  v_level integer;
  v_max_uses integer;
  v_uses_remaining integer;
  v_damage_bonus integer;
  v_heavy_armor boolean;
  v_benefits_active boolean;
  v_rage_active boolean;
  v_rage_state jsonb;
  v_resource_snapshot jsonb;
  v_class_resources jsonb;
  v_character jsonb;
  v_spellcasting jsonb;
  v_event_id uuid:=gen_random_uuid();
  v_result_id uuid:=gen_random_uuid();
  v_new_revision bigint;
  v_now timestamptz:=clock_timestamp();
  v_receipt_result jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_S02_BARBARIAN_RAGE_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_user_id IS NULL OR p_member_id IS NULL OR p_command_id IS NULL
     OR p_operation_id IS NULL OR p_request_id IS NULL OR p_receipt_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'V5_S02_BARBARIAN_RAGE_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:barbarian-rage:'||p_receipt_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:idem:'||p_room_id::text||':'||p_idempotency_key,0));

  SELECT * INTO v_owner
    FROM gm_combat.owner_command_receipts
   WHERE room_id=p_room_id AND idempotency_key=p_idempotency_key
   FOR UPDATE;
  IF FOUND THEN
    IF v_owner.command_id IS DISTINCT FROM p_command_id
       OR v_owner.request_digest IS DISTINCT FROM p_request_digest THEN
      RETURN jsonb_build_object('status','conflict','error_code','V5_S02_BARBARIAN_RAGE_IDEMPOTENCY_REUSE');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'receipt_id',p_receipt_id,'feature_key','barbarian_rage',
      'action',v_owner.receipt->>'action',
      'active',coalesce((v_owner.receipt->>'active')::boolean,false),
      'benefits_active',coalesce((v_owner.receipt->>'benefits_active')::boolean,false),
      'uses_remaining',coalesce((v_owner.receipt->>'uses_remaining')::integer,0),
      'damage_bonus',coalesce((v_owner.receipt->>'damage_bonus')::integer,0),
      'resulting_revision',v_owner.resulting_revision,
      'receipt',v_owner.receipt
    );
  END IF;

  SELECT * INTO v_receipt
    FROM gm_s02.barbarian_rage_receipts
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.user_id IS DISTINCT FROM p_user_id
     OR v_receipt.encounter_id IS DISTINCT FROM p_encounter_id THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_BARBARIAN_RAGE_RECEIPT_NOT_FOUND');
  END IF;
  IF v_receipt.applied_at IS NOT NULL THEN
    IF v_receipt.apply_operation_id IS DISTINCT FROM p_operation_id
       OR v_receipt.apply_result IS NULL THEN
      RETURN jsonb_build_object('status','conflict','error_code','V5_S02_BARBARIAN_RAGE_RECEIPT_ALREADY_APPLIED');
    END IF;
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'receipt_id',p_receipt_id,'feature_key','barbarian_rage',
      'action',v_receipt.apply_result->>'action',
      'active',coalesce((v_receipt.apply_result->>'active')::boolean,false),
      'benefits_active',coalesce((v_receipt.apply_result->>'benefits_active')::boolean,false),
      'uses_remaining',coalesce((v_receipt.apply_result->>'uses_remaining')::integer,0),
      'damage_bonus',coalesce((v_receipt.apply_result->>'damage_bonus')::integer,0),
      'resulting_revision',v_receipt.apply_result->'resulting_revision',
      'receipt',v_receipt.apply_result);
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND world_id=p_world_id AND campaign_id=p_campaign_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_BARBARIAN_RAGE_ENCOUNTER_REVISION_MISMATCH');
  END IF;
  IF v_receipt.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_receipt.turn_no IS DISTINCT FROM (SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id)
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_member_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_BARBARIAN_RAGE_TURN_CHANGED');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM p_user_id
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM v_receipt.sheet_revision THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_BARBARIAN_RAGE_PLAYER_BINDING_INVALID');
  END IF;
  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('barbarian','barbar')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_BARBARIAN_RAGE_CLASS_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20
     OR v_level IS DISTINCT FROM (v_receipt.result->>'class_level')::integer THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_BARBARIAN_RAGE_LEVEL_MISMATCH');
  END IF;
  v_action:=v_receipt.action;
  v_max_uses:=gm_s02.barbarian_rage_uses_2014(v_level);
  v_damage_bonus:=gm_s02.barbarian_rage_damage_2014(v_level);
  v_heavy_armor:=gm_s02.character_wears_heavy_armor_rage_2014(v_binding.approved_sheet);
  IF coalesce((v_receipt.result->>'heavy_armor_worn')::boolean,false) IS DISTINCT FROM v_heavy_armor THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_BARBARIAN_RAGE_ARMOR_CHANGED');
  END IF;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_BARBARIAN_RAGE_CHARACTER_REVISION_CHANGED');
  END IF;
  IF v_actor.hit_points<=0 OR EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_actor.conditions)='array'
          THEN v_actor.conditions ELSE '[]'::jsonb END
      ) condition(value)
     WHERE lower(coalesce(condition.value->>'condition_id',
       condition.value->>'conditionId',condition.value #>> '{}'))
       IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_BARBARIAN_RAGE_ACTOR_CANNOT_ACT');
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_turn.turn_id IS DISTINCT FROM v_receipt.turn_id
     OR v_turn.bonus_action_used THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_BARBARIAN_RAGE_BONUS_ACTION_UNAVAILABLE');
  END IF;

  v_rage_state:=coalesce(v_actor.resource_snapshot->'barbarian_rage','{}'::jsonb);
  v_rage_active:=coalesce((v_rage_state->>'active')::boolean,false);
  IF v_action='start' AND v_rage_active THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_BARBARIAN_RAGE_ALREADY_ACTIVE');
  ELSIF v_action='end' AND NOT v_rage_active THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_BARBARIAN_RAGE_NOT_ACTIVE');
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=p_room_id AND member_id=p_member_id AND feature_key='barbarian_rage'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_max_uses
     OR v_resource.reset_kind<>'long_rest' THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_BARBARIAN_RAGE_RESOURCE_INVALID');
  END IF;
  IF v_action='start' AND v_max_uses>0 AND v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_BARBARIAN_RAGE_NO_USES_REMAINING');
  END IF;

  v_uses_remaining:=v_resource.uses_remaining;
  IF v_action='start' THEN
    IF v_max_uses>0 THEN
      v_uses_remaining:=v_uses_remaining-1;
    END IF;
    v_benefits_active:=NOT v_heavy_armor;
    v_rage_state:=jsonb_build_object(
      'active',true,
      'benefits_active',v_benefits_active,
      'damage_bonus',v_damage_bonus,
      'started_round',v_turn.round_no,
      'started_turn_id',v_turn.turn_id,
      'hostile_attack_since_turn_start',false,
      'damage_taken_since_turn_start',false,
      'started_at',v_now,
      'ended_reason',null
    );
    v_rage_active:=true;
  ELSE
    v_benefits_active:=false;
    v_rage_state:=v_rage_state||jsonb_build_object(
      'active',false,'benefits_active',false,'ended_reason','player_action','ended_at',v_now
    );
    v_rage_active:=false;
  END IF;

  v_resource_snapshot:=coalesce(v_actor.resource_snapshot,'{}'::jsonb)
    ||jsonb_build_object('barbarian_rage',v_rage_state);
  UPDATE gm_combat.combatant_states
     SET resource_snapshot=v_resource_snapshot,
         state_revision=state_revision+1,
         updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_uses_remaining,updated_at=v_now
   WHERE room_id=p_room_id AND member_id=p_member_id AND feature_key='barbarian_rage';

  UPDATE gm_combat.turn_economy
     SET bonus_action_used=true,revision=revision+1,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_member_id::text AND turn_id=v_turn.turn_id;

  SELECT character INTO v_character
    FROM public.dnd_players
   WHERE id=p_member_id AND room_id=p_room_id AND role='player'
   FOR UPDATE;
  IF v_character IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_BARBARIAN_RAGE_PLAYER_CHARACTER_MISSING');
  END IF;
  v_class_resources:=coalesce(v_character->'classResources','{}'::jsonb)
    ||jsonb_build_object('barbarian.rage',jsonb_build_object(
      'max',v_max_uses,
      'current',v_uses_remaining,
      'recharge','long_rest',
      'active',v_rage_active,
      'benefitsActive',v_benefits_active
    ));
  v_character:=jsonb_set(v_character,'{classResources}',v_class_resources,true);
  v_spellcasting:=coalesce(v_character->'spellcasting','{}'::jsonb);
  IF v_action='start' THEN
    -- Entering Rage immediately ends any existing concentration.
    v_spellcasting:=v_spellcasting||jsonb_build_object(
      'concentration',null,'concentrationStartedAt',null,
      'concentrationDurationMultiplier',null
    );
    v_character:=jsonb_set(v_character,'{spellcasting}',v_spellcasting,true);
    v_resource_snapshot:=jsonb_set(
      coalesce(v_resource_snapshot,'{}'::jsonb),
      '{spellcasting}',v_spellcasting,true
    );
    UPDATE gm_combat.combatant_states
       SET resource_snapshot=v_resource_snapshot,
           state_revision=state_revision+1,updated_at=v_now
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id
       AND actor_id=p_member_id::text;
  END IF;
  UPDATE public.dnd_players
     SET character=v_character
   WHERE id=p_member_id AND room_id=p_room_id AND role='player';

  UPDATE gm_s02.bindings
     SET approved_sheet=jsonb_set(
       jsonb_set(coalesce(approved_sheet,'{}'::jsonb),'{classResources}',v_class_resources,true),
       '{spellcasting}',v_spellcasting,true
     )
   WHERE room_id=p_room_id AND member_id=p_member_id AND user_id=p_user_id
     AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_S02_BARBARIAN_RAGE_APPROVAL_SYNC_FAILED'; END IF;

  v_new_revision:=v_encounter.revision+1;
  UPDATE gm_combat.encounters
     SET revision=v_new_revision,updated_at=v_now
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id;

  v_receipt_result:=jsonb_build_object(
    'feature_key','barbarian_rage',
    'feature_outcome',CASE WHEN v_action='start' THEN 'started' ELSE 'ended' END,
    'action',v_action,
    'active',v_rage_active,
    'benefits_active',v_benefits_active,
    'heavy_armor_worn',v_heavy_armor,
    'damage_bonus',CASE WHEN v_benefits_active THEN v_damage_bonus ELSE 0 END,
    'uses_remaining',v_uses_remaining,
    'maximum_uses',v_max_uses,
    'turn_id',v_turn.turn_id,
    'resulting_revision',v_new_revision,
    'status','committed'
  );

  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,p_operation_id,p_command_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,
    v_new_revision,1,'combat.class_feature.barbarian_rage.applied',
    jsonb_build_object('operation_id',p_operation_id,'actor_id',p_member_id::text,
      'action',v_action,'rage',v_rage_state,'uses_remaining',v_uses_remaining),
    'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,v_new_revision,
    'combat.class_feature.barbarian_rage.applied',
    jsonb_build_object('event_id',v_event_id,'encounter_id',p_encounter_id,
      'aggregate_revision',v_new_revision,'event_type','combat.class_feature.barbarian_rage.applied',
      'result',v_receipt_result),
    'pending'
  );

  v_receipt_result:=v_receipt_result||jsonb_build_object(
    'receipt_id',p_receipt_id,'event_id',v_event_id,'operation_id',p_operation_id
  );
  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,
    committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,p_world_id,p_campaign_id,p_request_id,
    p_idempotency_key,p_request_digest,'committed',v_result_id,v_new_revision,
    ARRAY[v_event_id],v_receipt_result
  );

  UPDATE gm_s02.barbarian_rage_receipts
     SET applied_at=v_now,apply_operation_id=p_operation_id,apply_result=v_receipt_result
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status','committed',
    'receipt_id',p_receipt_id,'feature_key','barbarian_rage',
    'feature_outcome',v_receipt_result->>'feature_outcome','action',v_action,
    'active',v_rage_active,'benefits_active',v_benefits_active,
    'heavy_armor_worn',v_heavy_armor,
    'damage_bonus',CASE WHEN v_benefits_active THEN v_damage_bonus ELSE 0 END,
    'uses_remaining',v_uses_remaining,'maximum_uses',v_max_uses,
    'resulting_revision',v_new_revision,
    'committed_event_ids',jsonb_build_array(v_event_id),
    'receipt',v_receipt_result,
    'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
      'action','do_not_retry','retry_after_ms',null),
    'completed_at',v_now
  );
END;
$fn$;

ALTER FUNCTION public.s02_roll_gm_barbarian_rage_v1(text,text,text) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_apply_s02_barbarian_rage_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_barbarian_rage_v1(text,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_barbarian_rage_v1(text,text,text) TO authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_apply_s02_barbarian_rage_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_apply_s02_barbarian_rage_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) TO service_role;

-- Extend either supported generation of the shared class-feature rest RPC.
-- The isolated CI fixture starts from the Second Wind implementation, while
-- production has the later Paladin implementation. Both are patched in-place.
DO $patch$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_anchor text;
  v_level_declared boolean;
BEGIN
  v_definition:=pg_get_functiondef('public.s02_apply_class_feature_rest_v1(text,text,text)'::regprocedure);

  -- Match the class allow-list regardless of pg_get_functiondef whitespace.
  v_old:=substring(
    v_definition FROM 'NOT IN[[:space:]]*[(][^)]*fighter[^)]*savasci[^)]*[)]'
  );
  IF v_old IS NULL THEN
    RAISE EXCEPTION 'BARBARIAN_RAGE_REST_CLASS_GUARD_ANCHOR_MISSING';
  END IF;
  IF position('paladin' IN v_old)>0 THEN
    v_new:='NOT IN (''fighter'',''savasci'',''paladin'',''barbarian'',''barbar'')';
  ELSE
    v_new:='NOT IN (''fighter'',''savasci'',''barbarian'',''barbar'')';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_level_declared:=position('v_level integer;' IN v_definition)>0;
  IF NOT v_level_declared THEN
    v_old:='  v_binding gm_s02.bindings%ROWTYPE;';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'BARBARIAN_RAGE_REST_DECLARATION_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,
      v_old||E'\n  v_level integer;');
  END IF;

  IF position('v_rage_uses integer;' IN v_definition)=0 THEN
    v_old:=CASE WHEN v_level_declared THEN '  v_level integer;' ELSE '  v_level integer;' END;
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'BARBARIAN_RAGE_REST_LEVEL_DECLARATION_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_old||E'\n  v_rage_uses integer;');
  END IF;

  v_new:=E'  IF lower(translate(coalesce(v_binding.approved_sheet->>''class'',''''),''çğıöşü'',''cgiosu'')) IN (''barbarian'',''barbar'') THEN\n'
    ||E'    IF v_request_data->>''kind''<>''long'' THEN\n'
    ||E'      RETURN jsonb_build_object(''status'',''ignored'',''feature_key'',''barbarian_rage'',''reset_kind'',''long_rest'',''rest_request_id'',p_request_id);\n'
    ||E'    END IF;\n'
    ||E'    v_level:=coalesce(nullif(v_binding.approved_sheet->>''level'','''')::integer,0);\n'
    ||E'    IF v_level NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION ''S02_BARBARIAN_RAGE_REST_LEVEL_INVALID''; END IF;\n'
    ||E'    v_rage_uses:=gm_s02.barbarian_rage_uses_2014(v_level);\n'
    ||E'    INSERT INTO gm_s02.class_feature_resources(room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision,last_rest_request_id)\n'
    ||E'    VALUES(v_room.id,v_member,''barbarian_rage'',v_rage_uses,v_rage_uses,''long_rest'',v_binding.revision,p_request_id)\n'
    ||E'    ON CONFLICT(room_id,member_id,feature_key) DO UPDATE\n'
    ||E'      SET maximum_uses=EXCLUDED.maximum_uses,uses_remaining=EXCLUDED.uses_remaining,reset_kind=''long_rest'',\n'
    ||E'          source_revision=EXCLUDED.source_revision,last_rest_request_id=EXCLUDED.last_rest_request_id,updated_at=clock_timestamp()\n'
    ||E'      WHERE gm_s02.class_feature_resources.last_rest_request_id IS DISTINCT FROM EXCLUDED.last_rest_request_id;\n'
    ||E'    UPDATE public.dnd_players player SET character=jsonb_set(coalesce(player.character,''{}''::jsonb),''{classResources}'',\n'
    ||E'      coalesce(player.character->''classResources'',''{}''::jsonb)||jsonb_build_object(''barbarian.rage'',jsonb_build_object(''max'',v_rage_uses,''current'',v_rage_uses,''recharge'',''long_rest'',''active'',false,''benefitsActive'',false)),true)\n'
    ||E'     WHERE player.id=v_member AND player.room_id=v_room.id AND player.role=''player'';\n'
    ||E'    UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(coalesce(resource_snapshot,''{}''::jsonb),''{barbarian_rage}'',\n'
    ||E'      coalesce(resource_snapshot->''barbarian_rage'',''{}''::jsonb)||jsonb_build_object(''active'',false,''benefits_active'',false,''ended_reason'',''long_rest''),true),\n'
    ||E'      state_revision=state_revision+1,updated_at=clock_timestamp()\n'
    ||E'     WHERE room_id=v_room.id AND actor_id=v_member::text;\n'
    ||E'    UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(coalesce(approved_sheet,''{}''::jsonb),''{classResources}'',\n'
    ||E'      coalesce(approved_sheet->''classResources'',''{}''::jsonb)||jsonb_build_object(''barbarian.rage'',jsonb_build_object(''max'',v_rage_uses,''current'',v_rage_uses,''recharge'',''long_rest'',''active'',false,''benefitsActive'',false)),true)\n'
    ||E'     WHERE room_id=v_room.id AND member_id=v_member AND user_id=v_user AND approved_revision=revision;\n'
    ||E'    RETURN jsonb_build_object(''status'',''committed'',''feature_key'',''barbarian_rage'',''maximum_uses'',v_rage_uses,\n'
    ||E'      ''uses_remaining'',v_rage_uses,''reset_kind'',''long_rest'',''rest_request_id'',p_request_id);\n'
    ||E'  END IF;\n\n';

  v_anchor:='  IF v_class=''paladin'' THEN';
  IF position(v_anchor IN v_definition)=0 THEN
    v_anchor:='  INSERT INTO gm_s02.class_feature_resources(';
  END IF;
  IF position(v_anchor IN v_definition)=0 THEN
    RAISE EXCEPTION 'BARBARIAN_RAGE_REST_BRANCH_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_anchor,v_new||v_anchor);
  EXECUTE v_definition;
END;
$patch$;

-- Rage resistance is applied by the authoritative damage resolver, not a client
-- supplied defense list. The activity bit also feeds the Rage end-of-turn rule.
DO $patch$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef('public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure);
  v_old:=E'      v_resistant:=coalesce(v_def->''damageResistances'',''[]''::jsonb) ? v_damage_type\n'
    ||E'        OR coalesce((v_def->>''allDamageResistance'')::boolean,false)\n'
    ||E'        OR (v_nonmagical AND coalesce((v_def->>''nonmagicalDamageResistance'')::boolean,false));';
  v_new:=E'      v_resistant:=coalesce(v_def->''damageResistances'',''[]''::jsonb) ? v_damage_type\n'
    ||E'        OR coalesce((v_def->>''allDamageResistance'')::boolean,false)\n'
    ||E'        OR (v_nonmagical AND coalesce((v_def->>''nonmagicalDamageResistance'')::boolean,false))\n'
    ||E'        OR (coalesce((v_state.resource_snapshot #>> ''{barbarian_rage,active}'')::boolean,false)\n'
    ||E'          AND coalesce((v_state.resource_snapshot #>> ''{barbarian_rage,benefits_active}'')::boolean,false)\n'
    ||E'          AND v_damage_type IN (''bludgeoning'',''piercing'',''slashing''));';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'BARBARIAN_RAGE_DAMAGE_RESISTANCE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'    UPDATE gm_combat.combatant_states\n'
    ||E'       SET hit_points=v_hp,temporary_hit_points=v_temp,conditions=v_conditions,\n'
    ||E'           state_revision=state_revision+1,updated_at=v_now\n'
    ||E'     WHERE encounter_id=p_encounter_id AND actor_id=v_target;';
  v_new:=E'    UPDATE gm_combat.combatant_states\n'
    ||E'       SET hit_points=v_hp,temporary_hit_points=v_temp,conditions=v_conditions,\n'
    ||E'           resource_snapshot=CASE\n'
    ||E'             WHEN v_effect_type=''damage'' AND v_hp<=0\n'
    ||E'               AND coalesce((v_state.resource_snapshot #>> ''{barbarian_rage,active}'')::boolean,false)\n'
    ||E'               THEN jsonb_set(coalesce(v_state.resource_snapshot,''{}''::jsonb),''{barbarian_rage}'',\n'
    ||E'                 coalesce(v_state.resource_snapshot->''barbarian_rage'',''{}''::jsonb)||jsonb_build_object(''active'',false,''benefits_active'',false,''ended_reason'',''unconscious''),true)\n'
    ||E'             WHEN v_effect_type=''damage'' AND v_final>0\n'
    ||E'               AND coalesce((v_state.resource_snapshot #>> ''{barbarian_rage,active}'')::boolean,false)\n'
    ||E'               THEN jsonb_set(coalesce(v_state.resource_snapshot,''{}''::jsonb),''{barbarian_rage,damage_taken_since_turn_start}'',''true''::jsonb,true)\n'
    ||E'             ELSE v_state.resource_snapshot END,\n'
    ||E'           state_revision=state_revision+1,updated_at=v_now\n'
    ||E'     WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=v_target;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'BARBARIAN_RAGE_DAMAGE_ACTIVITY_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch$;

-- Rage grants its damage bonus to Strength-based melee weapon attacks only.
-- A mapped hostile attack (hit or miss) also fulfils the activity clause.
DO $patch$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure);

  v_old:=E'  v_proficient boolean := false;';
  v_new:=v_old||E'\n  v_rage_state jsonb;\n'
    ||E'  v_rage_active boolean:=false;\n'
    ||E'  v_rage_applied boolean:=false;\n'
    ||E'  v_rage_bonus integer:=0;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'BARBARIAN_RAGE_ATTACK_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_attack_bonus:=v_modifier+CASE WHEN v_proficient THEN v_proficiency ELSE 0 END+v_magic_attack;';
  v_new:=v_old||E'\n'
    ||E'  v_rage_state:=coalesce(v_attacker.resource_snapshot->''barbarian_rage'',''{}''::jsonb);\n'
    ||E'  v_rage_active:=coalesce((v_rage_state->>''active'')::boolean,false);\n'
    ||E'  IF v_rage_active AND gm_s02.scene_actor_is_enemy_2014(v_room.id,v_encounter.encounter_id,v_target_id) THEN\n'
    ||E'    UPDATE gm_combat.combatant_states\n'
    ||E'       SET resource_snapshot=jsonb_set(coalesce(resource_snapshot,''{}''::jsonb),''{barbarian_rage,hostile_attack_since_turn_start}'',''true''::jsonb,true),\n'
    ||E'           state_revision=state_revision+1,updated_at=clock_timestamp()\n'
    ||E'     WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id AND actor_id=v_member::text;\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'BARBARIAN_RAGE_ATTACK_ROLL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'    v_damage_total:=greatest(0,v_damage_sum+v_damage_flat);';
  v_new:=E'    v_rage_applied:=v_rage_active\n'
    ||E'      AND coalesce((v_rage_state->>''benefits_active'')::boolean,false)\n'
    ||E'      AND v_ability=''str'' AND NOT v_ranged;\n'
    ||E'    IF v_rage_applied THEN\n'
    ||E'      v_rage_bonus:=coalesce((v_rage_state->>''damage_bonus'')::integer,0);\n'
    ||E'      v_damage_flat:=v_damage_flat+v_rage_bonus;\n'
    ||E'    END IF;\n'
    ||E'    v_damage_total:=greatest(0,v_damage_sum+v_damage_flat);';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'BARBARIAN_RAGE_ATTACK_DAMAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      ''damage_flat_bonus'',v_damage_flat,''damage_type'',v_damage_type,';
  v_new:=E'      ''damage_flat_bonus'',v_damage_flat,''rage_applied'',v_rage_applied,\n'
    ||E'      ''rage_damage_bonus'',v_rage_bonus,''damage_type'',v_damage_type,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'BARBARIAN_RAGE_ATTACK_RECEIPT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch$;

-- A Barbarian ends Rage at the end of a turn if it was inactive since the
-- previous turn (unless level 15 Persistent Rage), after ten combat rounds,
-- or immediately on unconsciousness. A hostile attack or actual damage taken
-- sets the two activity bits in authoritative S-02/Combat paths above.
DO $patch$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef('public.gm_v5_advance_turn_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text)'::regprocedure);
  v_old:=E'  v_receipt jsonb;';
  v_new:=v_old||E'\n  v_current_actor gm_combat.combatant_states%ROWTYPE;\n'
    ||E'  v_rage jsonb;\n  v_rage_active boolean:=false;\n'
    ||E'  v_rage_level integer:=1;\n  v_rage_ended boolean:=false;\n'
    ||E'  v_class_resources jsonb;\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'BARBARIAN_RAGE_ADVANCE_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_new_revision:=v_encounter.revision+1;';
  v_new:=E'  SELECT * INTO v_current_actor FROM gm_combat.combatant_states\n'
    ||E'   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_turn.actor_id\n'
    ||E'   FOR UPDATE;\n'
    ||E'  IF FOUND THEN\n'
    ||E'    v_rage:=coalesce(v_current_actor.resource_snapshot->''barbarian_rage'',''{}''::jsonb);\n'
    ||E'    v_rage_active:=coalesce((v_rage->>''active'')::boolean,false);\n'
    ||E'    IF v_rage_active THEN\n'
    ||E'      v_rage_level:=coalesce(nullif(v_current_actor.sheet_snapshot->>''level'','''')::integer,1);\n'
    ||E'      v_rage_ended:=v_current_actor.hit_points<=0\n'
    ||E'        OR (v_next_round-coalesce((v_rage->>''started_round'')::integer,v_turn.round_no))>=10\n'
    ||E'        OR (v_rage_level<15\n'
    ||E'          AND NOT coalesce((v_rage->>''hostile_attack_since_turn_start'')::boolean,false)\n'
    ||E'          AND NOT coalesce((v_rage->>''damage_taken_since_turn_start'')::boolean,false));\n'
    ||E'      IF v_rage_ended THEN\n'
    ||E'        v_rage:=v_rage||jsonb_build_object(''active'',false,''benefits_active'',false,\n'
    ||E'          ''ended_reason'',CASE WHEN v_current_actor.hit_points<=0 THEN ''unconscious''\n'
    ||E'            WHEN (v_next_round-coalesce((v_rage->>''started_round'')::integer,v_turn.round_no))>=10 THEN ''duration''\n'
    ||E'            ELSE ''inactivity'' END,''ended_at'',v_now);\n'
    ||E'      ELSE\n'
    ||E'        v_rage:=v_rage||jsonb_build_object(''hostile_attack_since_turn_start'',false,\n'
    ||E'          ''damage_taken_since_turn_start'',false);\n'
    ||E'      END IF;\n'
    ||E'      UPDATE gm_combat.combatant_states SET resource_snapshot=coalesce(resource_snapshot,''{}''::jsonb)||jsonb_build_object(''barbarian_rage'',v_rage),\n'
    ||E'        state_revision=state_revision+1,updated_at=v_now\n'
    ||E'       WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_turn.actor_id;\n'
    ||E'      IF v_rage_ended AND v_current_actor.actor_type=''player'' THEN\n'
    ||E'        UPDATE public.dnd_players SET character=jsonb_set(coalesce(character,''{}''::jsonb),''{classResources}'',\n'
    ||E'          coalesce(character->''classResources'',''{}''::jsonb)||jsonb_build_object(''barbarian.rage'',\n'
    ||E'            coalesce(character->''classResources''->''barbarian.rage'',''{}''::jsonb)||jsonb_build_object(''active'',false,''benefitsActive'',false)),true)\n'
    ||E'         WHERE id=v_turn.actor_id::uuid AND room_id=p_room_id AND role=''player'';\n'
    ||E'        SELECT character->''classResources'' INTO v_class_resources FROM public.dnd_players\n'
    ||E'         WHERE id=v_turn.actor_id::uuid AND room_id=p_room_id;\n'
    ||E'        UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(coalesce(approved_sheet,''{}''::jsonb),''{classResources}'',v_class_resources,true)\n'
    ||E'         WHERE room_id=p_room_id AND member_id=v_turn.actor_id::uuid AND approved_revision=revision;\n'
    ||E'      END IF;\n'
    ||E'    END IF;\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'BARBARIAN_RAGE_ADVANCE_APPLY_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch$;


-- Rage grants advantage on Strength checks and Strength saving throws.
-- Existing armor disadvantage is combined with the advantage using the
-- 2014 cancellation rule, yielding one normal d20 when both apply.
DO $patch$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef('public.s02_roll_gm_request(text,text,text,text,integer)'::regprocedure);
  v_old:=E'  v_armor_rule_disadvantage boolean := false;';
  v_new:=v_old||E'\n  v_rage_strength_advantage boolean := false;\n  v_roll_mode text := ''normal'';';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'BARBARIAN_RAGE_CHECK_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_armor_rule_disadvantage := gm_s02.character_armor_roll_disadvantage(v_character,v_ability,v_skill);';
  v_new:=v_old||E'\n'
    ||E'  IF p_request_kind=''check'' AND v_ability=''str'' AND v_kind IN (''kontrol'',''kurtarma'') THEN\n'
    ||E'    SELECT EXISTS (\n'
    ||E'      SELECT 1 FROM gm_combat.combatant_states cs\n'
    ||E'      JOIN gm_combat.encounters ce ON ce.room_id=cs.room_id AND ce.encounter_id=cs.encounter_id\n'
    ||E'      WHERE cs.room_id=v_room.id AND cs.actor_id=v_member::text AND ce.status=''active''\n'
    ||E'        AND coalesce((cs.resource_snapshot #>> ''{barbarian_rage,active}'')::boolean,false)\n'
    ||E'        AND coalesce((cs.resource_snapshot #>> ''{barbarian_rage,benefits_active}'')::boolean,false)\n'
    ||E'    ) INTO v_rage_strength_advantage;\n'
    ||E'  END IF;\n'
    ||E'  v_roll_mode:=CASE WHEN v_rage_strength_advantage AND v_armor_rule_disadvantage THEN ''normal''\n'
    ||E'    WHEN v_rage_strength_advantage THEN ''advantage''\n'
    ||E'    WHEN v_armor_rule_disadvantage THEN ''disadvantage'' ELSE ''normal'' END;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'BARBARIAN_RAGE_CHECK_MODE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'    CASE WHEN v_armor_rule_disadvantage THEN ''disadvantage'' ELSE ''normal'' END,';
  v_new:=E'    v_roll_mode,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'BARBARIAN_RAGE_CHECK_PERMIT_MODE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'    ''armor_rule_disadvantage'',v_armor_rule_disadvantage';
  v_new:=E'    ''armor_rule_disadvantage'',v_armor_rule_disadvantage,\n'
    ||E'    ''rage_strength_advantage'',v_rage_strength_advantage,\n'
    ||E'    ''roll_mode'',v_roll_mode';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'BARBARIAN_RAGE_CHECK_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch$;


-- If the V5 spell cast owner is installed in this database, refuse new spell
-- casts while Rage is active. The start receipt above also clears concentration.
DO $patch$
DECLARE
  v_signature regprocedure;
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_signature:=to_regprocedure(
    'public.gm_v5_cast_spell_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb)'
  );
  IF v_signature IS NOT NULL THEN
    v_definition:=pg_get_functiondef(v_signature);
    v_old:=E'  SELECT * INTO v_caster_state FROM gm_combat.combatant_states\n'
      ||E'   WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n'
      ||E'     AND actor_id=p_caster_member_id::text FOR UPDATE;\n'
      ||E'  IF NOT FOUND OR v_caster_state.actor_type<>''player''\n'
      ||E'     OR v_caster_state.source_revision IS DISTINCT FROM v_binding.revision THEN\n'
      ||E'    RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n'
      ||E'      ''error_code'',''SPELL_CAST_COMBATANT_REVISION_MISMATCH'');\n'
      ||E'  END IF;';
    v_new:=v_old||E'\n  IF coalesce((v_caster_state.resource_snapshot #>> ''{barbarian_rage,active}'')::boolean,false) THEN\n'
      ||E'    RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n'
      ||E'      ''error_code'',''SPELL_CAST_WHILE_RAGING'');\n'
      ||E'  END IF;';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'BARBARIAN_RAGE_SPELL_CAST_GUARD_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
    EXECUTE v_definition;
  END IF;
END;
$patch$;

NOTIFY pgrst,'reload schema';
COMMIT;
