-- D&D 5e 2014 Paladin: Lay on Hands healing receipt and long-rest pool reset.
-- The Paladin pool is persisted in the approved character's classResources map.
-- Healing, action consumption, pool spending and receipt application are atomic.
BEGIN;

CREATE TABLE gm_s02.lay_on_hands_receipts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  user_id uuid NOT NULL,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  turn_id uuid NOT NULL,
  turn_no integer NOT NULL,
  encounter_revision bigint NOT NULL CHECK (encounter_revision>=1),
  sheet_revision bigint NOT NULL CHECK (sheet_revision>=0),
  target_actor_id text NOT NULL CHECK (length(target_actor_id) BETWEEN 1 AND 100),
  points_requested integer NOT NULL CHECK (points_requested BETWEEN 1 AND 100),
  points_spent integer NOT NULL CHECK (points_spent BETWEEN 1 AND 100),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  applied_at timestamptz,
  apply_operation_id uuid,
  apply_result jsonb,
  CONSTRAINT gm_s02_lay_on_hands_one_receipt_per_turn_uq
    UNIQUE (room_id,member_id,encounter_id,turn_id)
);
ALTER TABLE gm_s02.lay_on_hands_receipts OWNER TO postgres;
ALTER TABLE gm_s02.lay_on_hands_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.lay_on_hands_receipts FROM PUBLIC,anon,authenticated,service_role;


-- Shared private 2014 grid-distance resolver. Both the player receipt path and
-- the signed Combat Owner recheck the same scene geometry; no client distance is trusted.
CREATE OR REPLACE FUNCTION gm_s02.scene_grid_distance_internal_2014(
  p_room_id uuid,
  p_encounter_id uuid,
  p_from_actor_id text,
  p_to_actor_id text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $function$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_count integer;
  v_to_count integer;
  v_from_state gm_combat.combatant_states%ROWTYPE;
  v_to_state gm_combat.combatant_states%ROWTYPE;
  v_from_size integer;
  v_to_size integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_width integer;
  v_height integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_cells integer;
BEGIN
  IF p_room_id IS NULL OR p_encounter_id IS NULL
     OR nullif(btrim(coalesce(p_from_actor_id,'')),'') IS NULL
     OR nullif(btrim(coalesce(p_to_actor_id,'')),'') IS NULL THEN
    RETURN jsonb_build_object('status','input_invalid');
  END IF;

  -- Touching oneself is always in reach, even when no tactical grid is active.
  IF p_from_actor_id=p_to_actor_id THEN
    RETURN jsonb_build_object(
      'status','ok','distance_cells',0,'distance_feet',0,
      'measurement','self_touch','obstacles_checked',false
    );
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=p_room_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','no_scene'); END IF;
  IF v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true' THEN
    RETURN jsonb_build_object('status','grid_disabled','scene_revision',v_scene.revision);
  END IF;
  IF v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text THEN
    RETURN jsonb_build_object('status','scene_encounter_mismatch','scene_revision',v_scene.revision);
  END IF;
  IF jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array'
     OR coalesce(v_scene.scene_json->>'width','') !~ '^[0-9]+
  p_code text,
  p_invite text,
  p_target_actor_id text,
  p_points_requested integer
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
  v_player public.dnd_players%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_existing gm_s02.lay_on_hands_receipts%ROWTYPE;
  v_resource jsonb;
  v_level integer;
  v_max_points integer;
  v_current_points integer;
  v_healing integer;
  v_target_type text;
  v_distance jsonb;
  v_receipt_id uuid;
  v_result jsonb;
BEGIN
  IF p_target_actor_id IS NULL OR length(p_target_actor_id) NOT BETWEEN 1 AND 100
     OR p_points_requested IS NULL OR p_points_requested NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;

  -- Serialize receipt preparation with all authoritative V5 combat writes.
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));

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
       NOT IN ('paladin')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_PALADIN_REQUIRED';
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_LEVEL_INVALID';
  END IF;
  v_max_points:=v_level*5;

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_PLAYER_NOT_FOUND';
  END IF;
  v_resource:=v_player.character->'classResources'->'paladin.lay_on_hands';
  IF v_resource IS NULL THEN
    v_current_points:=v_max_points;
    UPDATE public.dnd_players
       SET character=jsonb_set(
         coalesce(character,'{}'::jsonb),
         '{classResources}',
         coalesce(character->'classResources','{}'::jsonb) ||
           jsonb_build_object(
             'paladin.lay_on_hands',
             jsonb_build_object('max',v_max_points,'current',v_max_points,'recharge','long_rest')
           ),
         true
       )
     WHERE id=v_member AND room_id=v_room.id AND role='player';
  ELSE
    IF coalesce(v_resource->>'max','') !~ '^[0-9]+$'
       OR coalesce(v_resource->>'current','') !~ '^[0-9]+$'
       OR (v_resource->>'max')::integer<>v_max_points
       OR (v_resource->>'current')::integer NOT BETWEEN 0 AND v_max_points THEN
      RAISE EXCEPTION 'S02_LAY_ON_HANDS_RESOURCE_INVALID';
    END IF;
    v_current_points:=(v_resource->>'current')::integer;
  END IF;
  IF p_points_requested>v_current_points THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_INSUFFICIENT_POINTS';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;
  IF v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM v_member::text THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_NOT_PLAYERS_TURN';
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter.encounter_id
     AND room_id=v_room.id AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_TURN_ECONOMY_NOT_INITIALIZED'; END IF;

  SELECT * INTO v_existing
    FROM gm_s02.lay_on_hands_receipts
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

  IF v_turn.action_used THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTION_ALREADY_USED';
  END IF;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision
     OR v_actor.hit_points<=0 OR EXISTS (
       SELECT 1
         FROM jsonb_array_elements(
           CASE WHEN jsonb_typeof(v_actor.conditions)='array'
             THEN v_actor.conditions ELSE '[]'::jsonb END
         ) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','stunned','petrified')
     ) THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTOR_CANNOT_ACT';
  END IF;

  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=p_target_actor_id
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_NOT_FOUND'; END IF;

  v_distance:=gm_s02.scene_grid_distance_internal_2014(
    v_room.id,v_encounter.encounter_id,v_member::text,p_target_actor_id
  );
  IF v_distance->>'status' IS DISTINCT FROM 'ok' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_RANGE_UNVERIFIABLE';
  END IF;
  IF coalesce((v_distance->>'distance_feet')::integer,2147483647)>5 THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_OUT_OF_REACH';
  END IF;

  v_target_type:=lower(coalesce(
    v_target.sheet_snapshot #>> '{statBlock,type}',
    v_target.sheet_snapshot #>> '{statBlock,creatureType}',
    v_target.sheet_snapshot->>'creatureType',
    v_target.sheet_snapshot->>'creature_type',
    ''
  ));
  IF v_target.actor_type='npc' AND
     (v_target_type LIKE '%undead%' OR v_target_type LIKE '%construct%') THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_TYPE_IMMUNE';
  END IF;
  IF v_target.actor_type='npc' AND v_target_type='' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_TYPE_UNKNOWN';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',
      condition.value->>'conditionId',condition.value #>> '{}'))='dead'
  ) THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_DEAD';
  END IF;
  IF v_target.hit_points>=v_target.maximum_hit_points THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_FULL_HP';
  END IF;

  -- The requested amount is only an upper bound. The server spends exactly
  -- the HP actually restored, never points that would exceed missing HP.
  v_healing:=least(p_points_requested,v_current_points,
                   v_target.maximum_hit_points-v_target.hit_points);
  IF v_healing<1 THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_NO_HEALING_NEEDED'; END IF;
  v_receipt_id:=gen_random_uuid();
  v_result:=jsonb_build_object(
    'roll_kind','class_feature',
    'feature_key','lay_on_hands',
    'feature_name','Kutsal Dokunuş',
    'class_level',v_level,
    'points_requested',p_points_requested,
    'points_spent',v_healing,
    'healing_amount',v_healing,
    'encounter_id',v_encounter.encounter_id,
    'encounter_revision',v_encounter.revision,
    'turn_id',v_turn.turn_id,
    'turn_no',v_room.turn_no,
    'sheet_revision',v_binding.revision,
    'source_actor_id',v_member::text,
    'target_actor_id',p_target_actor_id,
    'touch_range_feet',5,
    'measured_distance_feet',(v_distance->>'distance_feet')::integer,
    'scene_revision',v_distance->'scene_revision'
  );
  INSERT INTO gm_s02.lay_on_hands_receipts(
    id,room_id,member_id,user_id,encounter_id,turn_id,turn_no,
    encounter_revision,sheet_revision,target_actor_id,
    points_requested,points_spent,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_user,v_encounter.encounter_id,
    v_turn.turn_id,v_room.turn_no,v_encounter.revision,v_binding.revision,
    p_target_actor_id,p_points_requested,v_healing,v_result
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (v_room.id,v_room.turn_no,v_member,'roll',
    format('Kutsal Dokunuş · %s Can iyileştirme · Havuzdan %s puan',
      v_healing,v_healing),'party');
  RETURN jsonb_build_object('status','ready','receipt_id',v_receipt_id,'result',v_result);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(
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
  v_receipt gm_s02.lay_on_hands_receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_resource jsonb;
  v_level integer;
  v_max_points integer;
  v_current_points integer;
  v_healing integer;
  v_healed integer;
  v_result jsonb;
  v_target_type text;
  v_distance jsonb;
  v_room public.dnd_rooms%ROWTYPE;
  v_conditions jsonb;
  v_target_previous_hp integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_S02_LAY_ON_HANDS_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_user_id IS NULL OR p_member_id IS NULL OR p_command_id IS NULL
     OR p_operation_id IS NULL OR p_request_id IS NULL OR p_receipt_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'V5_S02_LAY_ON_HANDS_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:lay-on-hands:'||p_receipt_id::text,0));

  SELECT * INTO v_receipt
    FROM gm_s02.lay_on_hands_receipts
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.user_id IS DISTINCT FROM p_user_id
     OR v_receipt.encounter_id IS DISTINCT FROM p_encounter_id THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_RECEIPT_NOT_FOUND');
  END IF;
  IF v_receipt.applied_at IS NOT NULL THEN
    IF v_receipt.apply_operation_id IS DISTINCT FROM p_operation_id
       OR v_receipt.apply_result IS NULL THEN
      RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_RECEIPT_ALREADY_APPLIED');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'receipt_id',p_receipt_id,'feature_key','lay_on_hands','feature_outcome','healing',
      'healing_amount',(v_receipt.result->>'healing_amount')::integer,
      'healed_amount',coalesce((v_receipt.apply_result #>> '{receipt,effects,0,healed}')::integer,0),
      'points_spent',v_receipt.points_spent,
      'target_actor_id',v_receipt.target_actor_id,
      'combat_result',v_receipt.apply_result,
      'resulting_revision',v_receipt.apply_result->'resulting_revision'
    );
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND world_id=p_world_id AND campaign_id=p_campaign_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_ENCOUNTER_REVISION_MISMATCH');
  END IF;
  IF v_receipt.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_receipt.turn_no IS DISTINCT FROM (SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id)
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_member_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_TURN_CHANGED');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM p_user_id
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM v_receipt.sheet_revision
     OR lower(coalesce(v_binding.approved_sheet->>'class',''))<>'paladin'
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR (v_binding.approved_sheet->>'level')::integer IS DISTINCT FROM
        (v_receipt.result->>'class_level')::integer
     OR v_receipt.result->>'feature_key'<>'lay_on_hands'
     OR v_receipt.result->>'encounter_id'<>p_encounter_id::text
     OR (v_receipt.result->>'points_spent')::integer IS DISTINCT FROM v_receipt.points_spent
     OR (v_receipt.result->>'healing_amount')::integer IS DISTINCT FROM v_receipt.points_spent THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_CHARACTER_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  v_max_points:=v_level*5;

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=p_member_id AND room_id=p_room_id AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_PLAYER_NOT_FOUND'); END IF;
  v_resource:=v_player.character->'classResources'->'paladin.lay_on_hands';
  IF jsonb_typeof(v_resource) IS DISTINCT FROM 'object'
     OR coalesce(v_resource->>'max','') !~ '^[0-9]+$'
     OR coalesce(v_resource->>'current','') !~ '^[0-9]+$'
     OR (v_resource->>'max')::integer<>v_max_points
     OR (v_resource->>'current')::integer NOT BETWEEN v_receipt.points_spent AND v_max_points THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_RESOURCE_CHANGED');
  END IF;
  v_current_points:=(v_resource->>'current')::integer;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision
     OR v_actor.hit_points<=0 OR EXISTS (
       SELECT 1
         FROM jsonb_array_elements(
           CASE WHEN jsonb_typeof(v_actor.conditions)='array'
             THEN v_actor.conditions ELSE '[]'::jsonb END
         ) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','stunned','petrified')
     ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_ACTOR_CANNOT_ACT');
  END IF;

  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=v_receipt.target_actor_id
   FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points>=v_target.maximum_hit_points THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_INVALID');
  END IF;
  SELECT * INTO v_room FROM public.dnd_rooms WHERE id=p_room_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_ROOM_NOT_FOUND');
  END IF;
  v_distance:=gm_s02.scene_grid_distance_internal_2014(
    p_room_id,p_encounter_id,p_member_id::text,v_receipt.target_actor_id
  );
  IF v_distance->>'status' IS DISTINCT FROM 'ok' THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_RANGE_UNVERIFIABLE');
  END IF;
  IF coalesce((v_distance->>'distance_feet')::integer,2147483647)>5 THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_OUT_OF_REACH');
  END IF;
  v_target_type:=lower(coalesce(
    v_target.sheet_snapshot #>> '{statBlock,type}',
    v_target.sheet_snapshot #>> '{statBlock,creatureType}',
    v_target.sheet_snapshot->>'creatureType',
    v_target.sheet_snapshot->>'creature_type',''
  ));
  IF v_target.actor_type='npc' AND
     (v_target_type LIKE '%undead%' OR v_target_type LIKE '%construct%' OR v_target_type='') THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_TYPE_INVALID');
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',condition.value #>> '{}'))='dead'
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_DEAD');
  END IF;
  v_target_previous_hp:=v_target.hit_points;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_turn.turn_id IS DISTINCT FROM v_receipt.turn_id OR v_turn.action_used THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_ACTION_UNAVAILABLE');
  END IF;

  v_healing:=v_receipt.points_spent;
  v_result:=public.gm_v5_apply_combat_effects_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    v_encounter.created_by,p_command_id,p_operation_id,p_request_id,
    p_idempotency_key,p_request_digest,
    jsonb_build_array(jsonb_build_object(
      'type','healing','target_actor_id',v_receipt.target_actor_id,
      'source_actor_id',p_member_id::text,'amount',v_healing
    ))
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  -- A creature that regains HP from 0 is no longer unconscious.
  -- Keep the combatant projection and the approved player sheet in sync.
  IF v_target_previous_hp=0
     AND coalesce((v_result #>> '{receipt,effects,0,healed}')::integer,0)>0 THEN
    SELECT coalesce(jsonb_agg(condition.value),'[]'::jsonb)
      INTO v_conditions
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
      ) condition(value)
     WHERE lower(coalesce(condition.value->>'condition_id',
       condition.value->>'conditionId',condition.value #>> '{}'))<>'unconscious';
    UPDATE gm_combat.combatant_states
       SET conditions=v_conditions,state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id
       AND actor_id=v_receipt.target_actor_id;
    IF v_target.actor_type='player' THEN
      UPDATE public.dnd_players
         SET character=jsonb_set(coalesce(character,'{}'::jsonb),'{conditions}',v_conditions,true)
       WHERE id=v_receipt.target_actor_id::uuid AND room_id=p_room_id AND role='player';
      UPDATE gm_s02.bindings
         SET approved_sheet=jsonb_set(coalesce(approved_sheet,'{}'::jsonb),'{conditions}',v_conditions,true)
       WHERE room_id=p_room_id AND member_id=v_receipt.target_actor_id::uuid;
      UPDATE gm_combat.combatant_states
         SET sheet_snapshot=(SELECT approved_sheet FROM gm_s02.bindings
                              WHERE room_id=p_room_id AND member_id=v_receipt.target_actor_id::uuid)
       WHERE room_id=p_room_id AND encounter_id=p_encounter_id
         AND actor_id=v_receipt.target_actor_id;
    END IF;
  END IF;

  UPDATE gm_combat.turn_economy
     SET action_used=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=p_member_id::text;
  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),
       '{classResources}',
       coalesce(character->'classResources','{}'::jsonb) ||
         jsonb_build_object(
           'paladin.lay_on_hands',
           jsonb_build_object(
             'max',v_max_points,'current',v_current_points-v_receipt.points_spent,
             'recharge','long_rest'
           )
         ),
       true
     )
   WHERE id=p_member_id AND room_id=p_room_id AND role='player';

  v_healed:=coalesce((v_result #>> '{receipt,effects,0,healed}')::integer,0);
  UPDATE gm_s02.lay_on_hands_receipts
     SET applied_at=clock_timestamp(),apply_operation_id=p_operation_id,apply_result=v_result
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status',v_result->>'status',
    'receipt_id',p_receipt_id,'feature_key','lay_on_hands','feature_outcome','healing',
    'healing_amount',v_healing,'healed_amount',v_healed,
    'points_spent',v_receipt.points_spent,'points_remaining',v_current_points-v_receipt.points_spent,
    'target_actor_id',v_receipt.target_actor_id,
    'combat_result',v_result,'resulting_revision',v_result->'resulting_revision'
  );
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_apply_class_feature_rest_v1(
  p_code text,
  p_invite text,
  p_request_id text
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
  v_request_id bigint;
  v_request_data jsonb;
  v_missing integer;
  v_declined integer;
  v_applied boolean;
  v_class text;
  v_level integer;
  v_player public.dnd_players%ROWTYPE;
BEGIN
  IF p_request_id IS NULL OR length(p_request_id) NOT BETWEEN 1 AND 120 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_INVALID';
  END IF;
  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_APPROVED_SHEET_REQUIRED';
  END IF;
  v_class:=lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'));
  IF v_class NOT IN ('fighter','savasci','paladin')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','ignored');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_LEVEL_INVALID';
  END IF;

  -- The request itself is found separately because the stream contains vote and
  -- applied events. Bind it to the authenticated requester's player message.
  SELECT m.id,
         substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb
    INTO v_request_id,v_request_data
    FROM public.dnd_messages m
   WHERE m.room_id=v_room.id AND m.kind='action'
     AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
     AND right(m.content,2)=']]'
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'action'='request'
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'id'=p_request_id
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'requesterId'=m.player_id::text
   ORDER BY m.id DESC LIMIT 1;
  IF v_request_id IS NULL THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_NOT_FOUND'; END IF;
  IF v_request_data->>'kind' NOT IN ('short','long') THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_KIND_INVALID';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.dnd_messages m
     WHERE m.room_id=v_room.id AND m.kind='action' AND right(m.content,2)=']]'
       AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='cancel'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
       AND m.player_id::text=v_request_data->>'requesterId'
  ) THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_CANCELLED'; END IF;

  SELECT count(*)::integer INTO v_missing
    FROM public.dnd_players p
   WHERE p.room_id=v_room.id AND p.role='player'
     AND p.id::text<>v_request_data->>'requesterId'
     AND NOT EXISTS (
       SELECT 1 FROM public.dnd_messages m
        WHERE m.room_id=v_room.id AND m.kind='action' AND m.player_id=p.id
          AND right(m.content,2)=']]'
          AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='approve'
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId'=p.id::text
     );
  SELECT count(*)::integer INTO v_declined
    FROM public.dnd_messages m
   WHERE m.room_id=v_room.id AND m.kind='action' AND right(m.content,2)=']]'
     AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
     AND m.player_id::text=(substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId')
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='decline'
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id;
  IF v_missing>0 OR v_declined>0 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_NOT_UNANIMOUS';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.dnd_messages m
     WHERE m.room_id=v_room.id AND m.kind='action' AND m.player_id=v_member
       AND right(m.content,2)=']]'
       AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='applied'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId'=v_member::text
  ) INTO v_applied;
  IF NOT v_applied THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_PLAYER_NOT_APPLIED'; END IF;

  IF EXISTS (
    SELECT 1 FROM gm_combat.encounters
     WHERE room_id=v_room.id AND status IN ('collecting_initiative','active','paused')
  ) THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_COMBAT_ACTIVE'; END IF;

  IF v_class='paladin' THEN
    IF v_request_data->>'kind'<>'long' THEN
      RETURN jsonb_build_object(
        'status','ignored','feature_key','lay_on_hands',
        'reset_kind','long_rest','rest_request_id',p_request_id
      );
    END IF;

    SELECT * INTO v_player
      FROM public.dnd_players
     WHERE id=v_member AND room_id=v_room.id AND role='player'
     FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_PLAYER_NOT_FOUND'; END IF;

    UPDATE public.dnd_players AS player
       SET character=jsonb_set(
         coalesce(player.character,'{}'::jsonb),
         '{classResources}',
         coalesce(player.character->'classResources','{}'::jsonb) ||
           jsonb_build_object(
             'paladin.lay_on_hands',
             jsonb_build_object('max',v_level*5,'current',v_level*5,'recharge','long_rest')
           ),
         true
       )
     WHERE player.id=v_member AND player.room_id=v_room.id AND player.role='player';

    RETURN jsonb_build_object(
      'status','committed','feature_key','lay_on_hands',
      'points_max',v_level*5,'points_remaining',v_level*5,
      'reset_kind','long_rest','rest_request_id',p_request_id
    );
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,
    source_revision,last_rest_request_id
  ) VALUES (
    v_room.id,v_member,'second_wind',1,1,'short_or_long_rest',
    v_binding.revision,p_request_id
  )
  ON CONFLICT (room_id,member_id,feature_key) DO UPDATE
    SET maximum_uses=1,uses_remaining=1,reset_kind='short_or_long_rest',
        source_revision=EXCLUDED.source_revision,
        last_rest_request_id=EXCLUDED.last_rest_request_id,
        updated_at=clock_timestamp()
  WHERE gm_s02.class_feature_resources.last_rest_request_id
        IS DISTINCT FROM EXCLUDED.last_rest_request_id;

  UPDATE public.dnd_players AS player
     SET character = jsonb_set(
       coalesce(player.character, '{}'::jsonb),
       '{classResources}',
       coalesce(player.character->'classResources', '{}'::jsonb) ||
         jsonb_build_object(
           'fighter.second_wind',
           coalesce(player.character->'classResources'->'fighter.second_wind', '{}'::jsonb) ||
             jsonb_build_object('max',1,'current',1,'recharge','short_or_long_rest')
         ),
       true
     )
   WHERE player.id=v_member
     AND player.room_id=v_room.id
     AND player.role='player';

  RETURN jsonb_build_object('status','committed','feature_key','second_wind',
    'uses_remaining',1,'reset_kind','short_or_long_rest','rest_request_id',p_request_id);
END;
$fn$;

ALTER FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) OWNER TO postgres;
ALTER FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) TO authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

     OR coalesce(v_scene.scene_json->>'height','') !~ '^[0-9]+
  p_code text,
  p_invite text,
  p_target_actor_id text,
  p_points_requested integer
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
  v_player public.dnd_players%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_existing gm_s02.lay_on_hands_receipts%ROWTYPE;
  v_resource jsonb;
  v_level integer;
  v_max_points integer;
  v_current_points integer;
  v_healing integer;
  v_target_type text;
  v_receipt_id uuid;
  v_result jsonb;
BEGIN
  IF p_target_actor_id IS NULL OR length(p_target_actor_id) NOT BETWEEN 1 AND 100
     OR p_points_requested IS NULL OR p_points_requested NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;

  -- Serialize receipt preparation with all authoritative V5 combat writes.
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));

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
       NOT IN ('paladin')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_PALADIN_REQUIRED';
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_LEVEL_INVALID';
  END IF;
  v_max_points:=v_level*5;

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_PLAYER_NOT_FOUND';
  END IF;
  v_resource:=v_player.character->'classResources'->'paladin.lay_on_hands';
  IF v_resource IS NULL THEN
    v_current_points:=v_max_points;
    UPDATE public.dnd_players
       SET character=jsonb_set(
         coalesce(character,'{}'::jsonb),
         '{classResources}',
         coalesce(character->'classResources','{}'::jsonb) ||
           jsonb_build_object(
             'paladin.lay_on_hands',
             jsonb_build_object('max',v_max_points,'current',v_max_points,'recharge','long_rest')
           ),
         true
       )
     WHERE id=v_member AND room_id=v_room.id AND role='player';
  ELSE
    IF coalesce(v_resource->>'max','') !~ '^[0-9]+$'
       OR coalesce(v_resource->>'current','') !~ '^[0-9]+$'
       OR (v_resource->>'max')::integer<>v_max_points
       OR (v_resource->>'current')::integer NOT BETWEEN 0 AND v_max_points THEN
      RAISE EXCEPTION 'S02_LAY_ON_HANDS_RESOURCE_INVALID';
    END IF;
    v_current_points:=(v_resource->>'current')::integer;
  END IF;
  IF p_points_requested>v_current_points THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_INSUFFICIENT_POINTS';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;
  IF v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM v_member::text THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_NOT_PLAYERS_TURN';
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter.encounter_id
     AND room_id=v_room.id AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_TURN_ECONOMY_NOT_INITIALIZED'; END IF;

  SELECT * INTO v_existing
    FROM gm_s02.lay_on_hands_receipts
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

  IF v_turn.action_used THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTION_ALREADY_USED';
  END IF;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision
     OR v_actor.hit_points<=0 OR EXISTS (
       SELECT 1
         FROM jsonb_array_elements(
           CASE WHEN jsonb_typeof(v_actor.conditions)='array'
             THEN v_actor.conditions ELSE '[]'::jsonb END
         ) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','stunned','petrified')
     ) THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTOR_CANNOT_ACT';
  END IF;

  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=p_target_actor_id
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_NOT_FOUND'; END IF;
  v_target_type:=lower(coalesce(
    v_target.sheet_snapshot #>> '{statBlock,type}',
    v_target.sheet_snapshot #>> '{statBlock,creatureType}',
    v_target.sheet_snapshot->>'creatureType',
    v_target.sheet_snapshot->>'creature_type',
    ''
  ));
  IF v_target.actor_type='npc' AND
     (v_target_type LIKE '%undead%' OR v_target_type LIKE '%construct%') THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_TYPE_IMMUNE';
  END IF;
  IF v_target.actor_type='npc' AND v_target_type='' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_TYPE_UNKNOWN';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',
      condition.value->>'conditionId',condition.value #>> '{}'))='dead'
  ) THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_DEAD';
  END IF;
  IF v_target.hit_points>=v_target.maximum_hit_points THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_FULL_HP';
  END IF;

  -- The requested amount is only an upper bound. The server spends exactly
  -- the HP actually restored, never points that would exceed missing HP.
  v_healing:=least(p_points_requested,v_current_points,
                   v_target.maximum_hit_points-v_target.hit_points);
  IF v_healing<1 THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_NO_HEALING_NEEDED'; END IF;
  v_receipt_id:=gen_random_uuid();
  v_result:=jsonb_build_object(
    'roll_kind','class_feature',
    'feature_key','lay_on_hands',
    'feature_name','Kutsal Dokunuş',
    'class_level',v_level,
    'points_requested',p_points_requested,
    'points_spent',v_healing,
    'healing_amount',v_healing,
    'encounter_id',v_encounter.encounter_id,
    'encounter_revision',v_encounter.revision,
    'turn_id',v_turn.turn_id,
    'turn_no',v_room.turn_no,
    'sheet_revision',v_binding.revision,
    'source_actor_id',v_member::text,
    'target_actor_id',p_target_actor_id
  );
  INSERT INTO gm_s02.lay_on_hands_receipts(
    id,room_id,member_id,user_id,encounter_id,turn_id,turn_no,
    encounter_revision,sheet_revision,target_actor_id,
    points_requested,points_spent,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_user,v_encounter.encounter_id,
    v_turn.turn_id,v_room.turn_no,v_encounter.revision,v_binding.revision,
    p_target_actor_id,p_points_requested,v_healing,v_result
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (v_room.id,v_room.turn_no,v_member,'roll',
    format('Kutsal Dokunuş · %s Can iyileştirme · Havuzdan %s puan',
      v_healing,v_healing),'party');
  RETURN jsonb_build_object('status','ready','receipt_id',v_receipt_id,'result',v_result);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(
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
  v_receipt gm_s02.lay_on_hands_receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_resource jsonb;
  v_level integer;
  v_max_points integer;
  v_current_points integer;
  v_healing integer;
  v_healed integer;
  v_result jsonb;
  v_target_type text;
  v_conditions jsonb;
  v_target_previous_hp integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_S02_LAY_ON_HANDS_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_user_id IS NULL OR p_member_id IS NULL OR p_command_id IS NULL
     OR p_operation_id IS NULL OR p_request_id IS NULL OR p_receipt_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'V5_S02_LAY_ON_HANDS_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:lay-on-hands:'||p_receipt_id::text,0));

  SELECT * INTO v_receipt
    FROM gm_s02.lay_on_hands_receipts
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.user_id IS DISTINCT FROM p_user_id
     OR v_receipt.encounter_id IS DISTINCT FROM p_encounter_id THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_RECEIPT_NOT_FOUND');
  END IF;
  IF v_receipt.applied_at IS NOT NULL THEN
    IF v_receipt.apply_operation_id IS DISTINCT FROM p_operation_id
       OR v_receipt.apply_result IS NULL THEN
      RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_RECEIPT_ALREADY_APPLIED');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'receipt_id',p_receipt_id,'feature_key','lay_on_hands','feature_outcome','healing',
      'healing_amount',(v_receipt.result->>'healing_amount')::integer,
      'healed_amount',coalesce((v_receipt.apply_result #>> '{receipt,effects,0,healed}')::integer,0),
      'points_spent',v_receipt.points_spent,
      'target_actor_id',v_receipt.target_actor_id,
      'combat_result',v_receipt.apply_result,
      'resulting_revision',v_receipt.apply_result->'resulting_revision'
    );
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND world_id=p_world_id AND campaign_id=p_campaign_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_ENCOUNTER_REVISION_MISMATCH');
  END IF;
  IF v_receipt.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_receipt.turn_no IS DISTINCT FROM (SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id)
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_member_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_TURN_CHANGED');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM p_user_id
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM v_receipt.sheet_revision
     OR lower(coalesce(v_binding.approved_sheet->>'class',''))<>'paladin'
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR (v_binding.approved_sheet->>'level')::integer IS DISTINCT FROM
        (v_receipt.result->>'class_level')::integer
     OR v_receipt.result->>'feature_key'<>'lay_on_hands'
     OR v_receipt.result->>'encounter_id'<>p_encounter_id::text
     OR (v_receipt.result->>'points_spent')::integer IS DISTINCT FROM v_receipt.points_spent
     OR (v_receipt.result->>'healing_amount')::integer IS DISTINCT FROM v_receipt.points_spent THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_CHARACTER_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  v_max_points:=v_level*5;

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=p_member_id AND room_id=p_room_id AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_PLAYER_NOT_FOUND'); END IF;
  v_resource:=v_player.character->'classResources'->'paladin.lay_on_hands';
  IF jsonb_typeof(v_resource) IS DISTINCT FROM 'object'
     OR coalesce(v_resource->>'max','') !~ '^[0-9]+$'
     OR coalesce(v_resource->>'current','') !~ '^[0-9]+$'
     OR (v_resource->>'max')::integer<>v_max_points
     OR (v_resource->>'current')::integer NOT BETWEEN v_receipt.points_spent AND v_max_points THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_RESOURCE_CHANGED');
  END IF;
  v_current_points:=(v_resource->>'current')::integer;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision
     OR v_actor.hit_points<=0 OR EXISTS (
       SELECT 1
         FROM jsonb_array_elements(
           CASE WHEN jsonb_typeof(v_actor.conditions)='array'
             THEN v_actor.conditions ELSE '[]'::jsonb END
         ) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','stunned','petrified')
     ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_ACTOR_CANNOT_ACT');
  END IF;

  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=v_receipt.target_actor_id
   FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points>=v_target.maximum_hit_points THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_INVALID');
  END IF;
  v_target_type:=lower(coalesce(
    v_target.sheet_snapshot #>> '{statBlock,type}',
    v_target.sheet_snapshot #>> '{statBlock,creatureType}',
    v_target.sheet_snapshot->>'creatureType',
    v_target.sheet_snapshot->>'creature_type',''
  ));
  IF v_target.actor_type='npc' AND
     (v_target_type LIKE '%undead%' OR v_target_type LIKE '%construct%' OR v_target_type='') THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_TYPE_INVALID');
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',condition.value #>> '{}'))='dead'
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_DEAD');
  END IF;
  v_target_previous_hp:=v_target.hit_points;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_turn.turn_id IS DISTINCT FROM v_receipt.turn_id OR v_turn.action_used THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_ACTION_UNAVAILABLE');
  END IF;

  v_healing:=v_receipt.points_spent;
  v_result:=public.gm_v5_apply_combat_effects_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    v_encounter.created_by,p_command_id,p_operation_id,p_request_id,
    p_idempotency_key,p_request_digest,
    jsonb_build_array(jsonb_build_object(
      'type','healing','target_actor_id',v_receipt.target_actor_id,
      'source_actor_id',p_member_id::text,'amount',v_healing
    ))
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  -- A creature that regains HP from 0 is no longer unconscious.
  -- Keep the combatant projection and the approved player sheet in sync.
  IF v_target_previous_hp=0
     AND coalesce((v_result #>> '{receipt,effects,0,healed}')::integer,0)>0 THEN
    SELECT coalesce(jsonb_agg(condition.value),'[]'::jsonb)
      INTO v_conditions
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
      ) condition(value)
     WHERE lower(coalesce(condition.value->>'condition_id',
       condition.value->>'conditionId',condition.value #>> '{}'))<>'unconscious';
    UPDATE gm_combat.combatant_states
       SET conditions=v_conditions,state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id
       AND actor_id=v_receipt.target_actor_id;
    IF v_target.actor_type='player' THEN
      UPDATE public.dnd_players
         SET character=jsonb_set(coalesce(character,'{}'::jsonb),'{conditions}',v_conditions,true)
       WHERE id=v_receipt.target_actor_id::uuid AND room_id=p_room_id AND role='player';
      UPDATE gm_s02.bindings
         SET approved_sheet=jsonb_set(coalesce(approved_sheet,'{}'::jsonb),'{conditions}',v_conditions,true)
       WHERE room_id=p_room_id AND member_id=v_receipt.target_actor_id::uuid;
      UPDATE gm_combat.combatant_states
         SET sheet_snapshot=(SELECT approved_sheet FROM gm_s02.bindings
                              WHERE room_id=p_room_id AND member_id=v_receipt.target_actor_id::uuid)
       WHERE room_id=p_room_id AND encounter_id=p_encounter_id
         AND actor_id=v_receipt.target_actor_id;
    END IF;
  END IF;

  UPDATE gm_combat.turn_economy
     SET action_used=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=p_member_id::text;
  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),
       '{classResources}',
       coalesce(character->'classResources','{}'::jsonb) ||
         jsonb_build_object(
           'paladin.lay_on_hands',
           jsonb_build_object(
             'max',v_max_points,'current',v_current_points-v_receipt.points_spent,
             'recharge','long_rest'
           )
         ),
       true
     )
   WHERE id=p_member_id AND room_id=p_room_id AND role='player';

  v_healed:=coalesce((v_result #>> '{receipt,effects,0,healed}')::integer,0);
  UPDATE gm_s02.lay_on_hands_receipts
     SET applied_at=clock_timestamp(),apply_operation_id=p_operation_id,apply_result=v_result
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status',v_result->>'status',
    'receipt_id',p_receipt_id,'feature_key','lay_on_hands','feature_outcome','healing',
    'healing_amount',v_healing,'healed_amount',v_healed,
    'points_spent',v_receipt.points_spent,'points_remaining',v_current_points-v_receipt.points_spent,
    'target_actor_id',v_receipt.target_actor_id,
    'combat_result',v_result,'resulting_revision',v_result->'resulting_revision'
  );
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_apply_class_feature_rest_v1(
  p_code text,
  p_invite text,
  p_request_id text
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
  v_request_id bigint;
  v_request_data jsonb;
  v_missing integer;
  v_declined integer;
  v_applied boolean;
  v_class text;
  v_level integer;
  v_player public.dnd_players%ROWTYPE;
BEGIN
  IF p_request_id IS NULL OR length(p_request_id) NOT BETWEEN 1 AND 120 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_INVALID';
  END IF;
  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_APPROVED_SHEET_REQUIRED';
  END IF;
  v_class:=lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'));
  IF v_class NOT IN ('fighter','savasci','paladin')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','ignored');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_LEVEL_INVALID';
  END IF;

  -- The request itself is found separately because the stream contains vote and
  -- applied events. Bind it to the authenticated requester's player message.
  SELECT m.id,
         substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb
    INTO v_request_id,v_request_data
    FROM public.dnd_messages m
   WHERE m.room_id=v_room.id AND m.kind='action'
     AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
     AND right(m.content,2)=']]'
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'action'='request'
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'id'=p_request_id
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'requesterId'=m.player_id::text
   ORDER BY m.id DESC LIMIT 1;
  IF v_request_id IS NULL THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_NOT_FOUND'; END IF;
  IF v_request_data->>'kind' NOT IN ('short','long') THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_KIND_INVALID';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.dnd_messages m
     WHERE m.room_id=v_room.id AND m.kind='action' AND right(m.content,2)=']]'
       AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='cancel'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
       AND m.player_id::text=v_request_data->>'requesterId'
  ) THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_CANCELLED'; END IF;

  SELECT count(*)::integer INTO v_missing
    FROM public.dnd_players p
   WHERE p.room_id=v_room.id AND p.role='player'
     AND p.id::text<>v_request_data->>'requesterId'
     AND NOT EXISTS (
       SELECT 1 FROM public.dnd_messages m
        WHERE m.room_id=v_room.id AND m.kind='action' AND m.player_id=p.id
          AND right(m.content,2)=']]'
          AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='approve'
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId'=p.id::text
     );
  SELECT count(*)::integer INTO v_declined
    FROM public.dnd_messages m
   WHERE m.room_id=v_room.id AND m.kind='action' AND right(m.content,2)=']]'
     AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
     AND m.player_id::text=(substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId')
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='decline'
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id;
  IF v_missing>0 OR v_declined>0 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_NOT_UNANIMOUS';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.dnd_messages m
     WHERE m.room_id=v_room.id AND m.kind='action' AND m.player_id=v_member
       AND right(m.content,2)=']]'
       AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='applied'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId'=v_member::text
  ) INTO v_applied;
  IF NOT v_applied THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_PLAYER_NOT_APPLIED'; END IF;

  IF EXISTS (
    SELECT 1 FROM gm_combat.encounters
     WHERE room_id=v_room.id AND status IN ('collecting_initiative','active','paused')
  ) THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_COMBAT_ACTIVE'; END IF;

  IF v_class='paladin' THEN
    IF v_request_data->>'kind'<>'long' THEN
      RETURN jsonb_build_object(
        'status','ignored','feature_key','lay_on_hands',
        'reset_kind','long_rest','rest_request_id',p_request_id
      );
    END IF;

    SELECT * INTO v_player
      FROM public.dnd_players
     WHERE id=v_member AND room_id=v_room.id AND role='player'
     FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_PLAYER_NOT_FOUND'; END IF;

    UPDATE public.dnd_players AS player
       SET character=jsonb_set(
         coalesce(player.character,'{}'::jsonb),
         '{classResources}',
         coalesce(player.character->'classResources','{}'::jsonb) ||
           jsonb_build_object(
             'paladin.lay_on_hands',
             jsonb_build_object('max',v_level*5,'current',v_level*5,'recharge','long_rest')
           ),
         true
       )
     WHERE player.id=v_member AND player.room_id=v_room.id AND player.role='player';

    RETURN jsonb_build_object(
      'status','committed','feature_key','lay_on_hands',
      'points_max',v_level*5,'points_remaining',v_level*5,
      'reset_kind','long_rest','rest_request_id',p_request_id
    );
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,
    source_revision,last_rest_request_id
  ) VALUES (
    v_room.id,v_member,'second_wind',1,1,'short_or_long_rest',
    v_binding.revision,p_request_id
  )
  ON CONFLICT (room_id,member_id,feature_key) DO UPDATE
    SET maximum_uses=1,uses_remaining=1,reset_kind='short_or_long_rest',
        source_revision=EXCLUDED.source_revision,
        last_rest_request_id=EXCLUDED.last_rest_request_id,
        updated_at=clock_timestamp()
  WHERE gm_s02.class_feature_resources.last_rest_request_id
        IS DISTINCT FROM EXCLUDED.last_rest_request_id;

  UPDATE public.dnd_players AS player
     SET character = jsonb_set(
       coalesce(player.character, '{}'::jsonb),
       '{classResources}',
       coalesce(player.character->'classResources', '{}'::jsonb) ||
         jsonb_build_object(
           'fighter.second_wind',
           coalesce(player.character->'classResources'->'fighter.second_wind', '{}'::jsonb) ||
             jsonb_build_object('max',1,'current',1,'recharge','short_or_long_rest')
         ),
       true
     )
   WHERE player.id=v_member
     AND player.room_id=v_room.id
     AND player.role='player';

  RETURN jsonb_build_object('status','committed','feature_key','second_wind',
    'uses_remaining',1,'reset_kind','short_or_long_rest','rest_request_id',p_request_id);
END;
$fn$;

ALTER FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) OWNER TO postgres;
ALTER FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) TO authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
    RETURN jsonb_build_object('status','scene_geometry_invalid','scene_revision',v_scene.revision);
  END IF;
  v_width:=(v_scene.scene_json->>'width')::integer;
  v_height:=(v_scene.scene_json->>'height')::integer;

  SELECT count(*) INTO v_from_count
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_from_actor_id;
  SELECT count(*) INTO v_to_count
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_to_actor_id;
  IF v_from_count<>1 OR v_to_count<>1 THEN
    RETURN jsonb_build_object(
      'status','actor_token_not_uniquely_mapped',
      'from_count',v_from_count,'to_count',v_to_count,
      'scene_revision',v_scene.revision
    );
  END IF;

  SELECT e.value INTO v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_from_actor_id;
  SELECT e.value INTO v_to_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_to_actor_id;

  IF coalesce(v_from_token->>'kind','') NOT IN ('pc','ally','neutral','enemy')
     OR coalesce(v_to_token->>'kind','') NOT IN ('pc','ally','neutral','enemy')
     OR coalesce(v_from_token->>'x','') !~ '^[0-9]+
  p_code text,
  p_invite text,
  p_target_actor_id text,
  p_points_requested integer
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
  v_player public.dnd_players%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_existing gm_s02.lay_on_hands_receipts%ROWTYPE;
  v_resource jsonb;
  v_level integer;
  v_max_points integer;
  v_current_points integer;
  v_healing integer;
  v_target_type text;
  v_receipt_id uuid;
  v_result jsonb;
BEGIN
  IF p_target_actor_id IS NULL OR length(p_target_actor_id) NOT BETWEEN 1 AND 100
     OR p_points_requested IS NULL OR p_points_requested NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;

  -- Serialize receipt preparation with all authoritative V5 combat writes.
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));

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
       NOT IN ('paladin')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_PALADIN_REQUIRED';
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_LEVEL_INVALID';
  END IF;
  v_max_points:=v_level*5;

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_PLAYER_NOT_FOUND';
  END IF;
  v_resource:=v_player.character->'classResources'->'paladin.lay_on_hands';
  IF v_resource IS NULL THEN
    v_current_points:=v_max_points;
    UPDATE public.dnd_players
       SET character=jsonb_set(
         coalesce(character,'{}'::jsonb),
         '{classResources}',
         coalesce(character->'classResources','{}'::jsonb) ||
           jsonb_build_object(
             'paladin.lay_on_hands',
             jsonb_build_object('max',v_max_points,'current',v_max_points,'recharge','long_rest')
           ),
         true
       )
     WHERE id=v_member AND room_id=v_room.id AND role='player';
  ELSE
    IF coalesce(v_resource->>'max','') !~ '^[0-9]+$'
       OR coalesce(v_resource->>'current','') !~ '^[0-9]+$'
       OR (v_resource->>'max')::integer<>v_max_points
       OR (v_resource->>'current')::integer NOT BETWEEN 0 AND v_max_points THEN
      RAISE EXCEPTION 'S02_LAY_ON_HANDS_RESOURCE_INVALID';
    END IF;
    v_current_points:=(v_resource->>'current')::integer;
  END IF;
  IF p_points_requested>v_current_points THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_INSUFFICIENT_POINTS';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;
  IF v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM v_member::text THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_NOT_PLAYERS_TURN';
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter.encounter_id
     AND room_id=v_room.id AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_TURN_ECONOMY_NOT_INITIALIZED'; END IF;

  SELECT * INTO v_existing
    FROM gm_s02.lay_on_hands_receipts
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

  IF v_turn.action_used THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTION_ALREADY_USED';
  END IF;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision
     OR v_actor.hit_points<=0 OR EXISTS (
       SELECT 1
         FROM jsonb_array_elements(
           CASE WHEN jsonb_typeof(v_actor.conditions)='array'
             THEN v_actor.conditions ELSE '[]'::jsonb END
         ) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','stunned','petrified')
     ) THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTOR_CANNOT_ACT';
  END IF;

  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=p_target_actor_id
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_NOT_FOUND'; END IF;
  v_target_type:=lower(coalesce(
    v_target.sheet_snapshot #>> '{statBlock,type}',
    v_target.sheet_snapshot #>> '{statBlock,creatureType}',
    v_target.sheet_snapshot->>'creatureType',
    v_target.sheet_snapshot->>'creature_type',
    ''
  ));
  IF v_target.actor_type='npc' AND
     (v_target_type LIKE '%undead%' OR v_target_type LIKE '%construct%') THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_TYPE_IMMUNE';
  END IF;
  IF v_target.actor_type='npc' AND v_target_type='' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_TYPE_UNKNOWN';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',
      condition.value->>'conditionId',condition.value #>> '{}'))='dead'
  ) THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_DEAD';
  END IF;
  IF v_target.hit_points>=v_target.maximum_hit_points THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_FULL_HP';
  END IF;

  -- The requested amount is only an upper bound. The server spends exactly
  -- the HP actually restored, never points that would exceed missing HP.
  v_healing:=least(p_points_requested,v_current_points,
                   v_target.maximum_hit_points-v_target.hit_points);
  IF v_healing<1 THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_NO_HEALING_NEEDED'; END IF;
  v_receipt_id:=gen_random_uuid();
  v_result:=jsonb_build_object(
    'roll_kind','class_feature',
    'feature_key','lay_on_hands',
    'feature_name','Kutsal Dokunuş',
    'class_level',v_level,
    'points_requested',p_points_requested,
    'points_spent',v_healing,
    'healing_amount',v_healing,
    'encounter_id',v_encounter.encounter_id,
    'encounter_revision',v_encounter.revision,
    'turn_id',v_turn.turn_id,
    'turn_no',v_room.turn_no,
    'sheet_revision',v_binding.revision,
    'source_actor_id',v_member::text,
    'target_actor_id',p_target_actor_id
  );
  INSERT INTO gm_s02.lay_on_hands_receipts(
    id,room_id,member_id,user_id,encounter_id,turn_id,turn_no,
    encounter_revision,sheet_revision,target_actor_id,
    points_requested,points_spent,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_user,v_encounter.encounter_id,
    v_turn.turn_id,v_room.turn_no,v_encounter.revision,v_binding.revision,
    p_target_actor_id,p_points_requested,v_healing,v_result
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (v_room.id,v_room.turn_no,v_member,'roll',
    format('Kutsal Dokunuş · %s Can iyileştirme · Havuzdan %s puan',
      v_healing,v_healing),'party');
  RETURN jsonb_build_object('status','ready','receipt_id',v_receipt_id,'result',v_result);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(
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
  v_receipt gm_s02.lay_on_hands_receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_resource jsonb;
  v_level integer;
  v_max_points integer;
  v_current_points integer;
  v_healing integer;
  v_healed integer;
  v_result jsonb;
  v_target_type text;
  v_conditions jsonb;
  v_target_previous_hp integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_S02_LAY_ON_HANDS_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_user_id IS NULL OR p_member_id IS NULL OR p_command_id IS NULL
     OR p_operation_id IS NULL OR p_request_id IS NULL OR p_receipt_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'V5_S02_LAY_ON_HANDS_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:lay-on-hands:'||p_receipt_id::text,0));

  SELECT * INTO v_receipt
    FROM gm_s02.lay_on_hands_receipts
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.user_id IS DISTINCT FROM p_user_id
     OR v_receipt.encounter_id IS DISTINCT FROM p_encounter_id THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_RECEIPT_NOT_FOUND');
  END IF;
  IF v_receipt.applied_at IS NOT NULL THEN
    IF v_receipt.apply_operation_id IS DISTINCT FROM p_operation_id
       OR v_receipt.apply_result IS NULL THEN
      RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_RECEIPT_ALREADY_APPLIED');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'receipt_id',p_receipt_id,'feature_key','lay_on_hands','feature_outcome','healing',
      'healing_amount',(v_receipt.result->>'healing_amount')::integer,
      'healed_amount',coalesce((v_receipt.apply_result #>> '{receipt,effects,0,healed}')::integer,0),
      'points_spent',v_receipt.points_spent,
      'target_actor_id',v_receipt.target_actor_id,
      'combat_result',v_receipt.apply_result,
      'resulting_revision',v_receipt.apply_result->'resulting_revision'
    );
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND world_id=p_world_id AND campaign_id=p_campaign_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_ENCOUNTER_REVISION_MISMATCH');
  END IF;
  IF v_receipt.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_receipt.turn_no IS DISTINCT FROM (SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id)
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_member_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_TURN_CHANGED');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM p_user_id
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM v_receipt.sheet_revision
     OR lower(coalesce(v_binding.approved_sheet->>'class',''))<>'paladin'
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR (v_binding.approved_sheet->>'level')::integer IS DISTINCT FROM
        (v_receipt.result->>'class_level')::integer
     OR v_receipt.result->>'feature_key'<>'lay_on_hands'
     OR v_receipt.result->>'encounter_id'<>p_encounter_id::text
     OR (v_receipt.result->>'points_spent')::integer IS DISTINCT FROM v_receipt.points_spent
     OR (v_receipt.result->>'healing_amount')::integer IS DISTINCT FROM v_receipt.points_spent THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_CHARACTER_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  v_max_points:=v_level*5;

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=p_member_id AND room_id=p_room_id AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_PLAYER_NOT_FOUND'); END IF;
  v_resource:=v_player.character->'classResources'->'paladin.lay_on_hands';
  IF jsonb_typeof(v_resource) IS DISTINCT FROM 'object'
     OR coalesce(v_resource->>'max','') !~ '^[0-9]+$'
     OR coalesce(v_resource->>'current','') !~ '^[0-9]+$'
     OR (v_resource->>'max')::integer<>v_max_points
     OR (v_resource->>'current')::integer NOT BETWEEN v_receipt.points_spent AND v_max_points THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_RESOURCE_CHANGED');
  END IF;
  v_current_points:=(v_resource->>'current')::integer;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision
     OR v_actor.hit_points<=0 OR EXISTS (
       SELECT 1
         FROM jsonb_array_elements(
           CASE WHEN jsonb_typeof(v_actor.conditions)='array'
             THEN v_actor.conditions ELSE '[]'::jsonb END
         ) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','stunned','petrified')
     ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_ACTOR_CANNOT_ACT');
  END IF;

  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=v_receipt.target_actor_id
   FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points>=v_target.maximum_hit_points THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_INVALID');
  END IF;
  v_target_type:=lower(coalesce(
    v_target.sheet_snapshot #>> '{statBlock,type}',
    v_target.sheet_snapshot #>> '{statBlock,creatureType}',
    v_target.sheet_snapshot->>'creatureType',
    v_target.sheet_snapshot->>'creature_type',''
  ));
  IF v_target.actor_type='npc' AND
     (v_target_type LIKE '%undead%' OR v_target_type LIKE '%construct%' OR v_target_type='') THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_TYPE_INVALID');
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',condition.value #>> '{}'))='dead'
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_DEAD');
  END IF;
  v_target_previous_hp:=v_target.hit_points;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_turn.turn_id IS DISTINCT FROM v_receipt.turn_id OR v_turn.action_used THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_ACTION_UNAVAILABLE');
  END IF;

  v_healing:=v_receipt.points_spent;
  v_result:=public.gm_v5_apply_combat_effects_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    v_encounter.created_by,p_command_id,p_operation_id,p_request_id,
    p_idempotency_key,p_request_digest,
    jsonb_build_array(jsonb_build_object(
      'type','healing','target_actor_id',v_receipt.target_actor_id,
      'source_actor_id',p_member_id::text,'amount',v_healing
    ))
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  -- A creature that regains HP from 0 is no longer unconscious.
  -- Keep the combatant projection and the approved player sheet in sync.
  IF v_target_previous_hp=0
     AND coalesce((v_result #>> '{receipt,effects,0,healed}')::integer,0)>0 THEN
    SELECT coalesce(jsonb_agg(condition.value),'[]'::jsonb)
      INTO v_conditions
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
      ) condition(value)
     WHERE lower(coalesce(condition.value->>'condition_id',
       condition.value->>'conditionId',condition.value #>> '{}'))<>'unconscious';
    UPDATE gm_combat.combatant_states
       SET conditions=v_conditions,state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id
       AND actor_id=v_receipt.target_actor_id;
    IF v_target.actor_type='player' THEN
      UPDATE public.dnd_players
         SET character=jsonb_set(coalesce(character,'{}'::jsonb),'{conditions}',v_conditions,true)
       WHERE id=v_receipt.target_actor_id::uuid AND room_id=p_room_id AND role='player';
      UPDATE gm_s02.bindings
         SET approved_sheet=jsonb_set(coalesce(approved_sheet,'{}'::jsonb),'{conditions}',v_conditions,true)
       WHERE room_id=p_room_id AND member_id=v_receipt.target_actor_id::uuid;
      UPDATE gm_combat.combatant_states
         SET sheet_snapshot=(SELECT approved_sheet FROM gm_s02.bindings
                              WHERE room_id=p_room_id AND member_id=v_receipt.target_actor_id::uuid)
       WHERE room_id=p_room_id AND encounter_id=p_encounter_id
         AND actor_id=v_receipt.target_actor_id;
    END IF;
  END IF;

  UPDATE gm_combat.turn_economy
     SET action_used=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=p_member_id::text;
  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),
       '{classResources}',
       coalesce(character->'classResources','{}'::jsonb) ||
         jsonb_build_object(
           'paladin.lay_on_hands',
           jsonb_build_object(
             'max',v_max_points,'current',v_current_points-v_receipt.points_spent,
             'recharge','long_rest'
           )
         ),
       true
     )
   WHERE id=p_member_id AND room_id=p_room_id AND role='player';

  v_healed:=coalesce((v_result #>> '{receipt,effects,0,healed}')::integer,0);
  UPDATE gm_s02.lay_on_hands_receipts
     SET applied_at=clock_timestamp(),apply_operation_id=p_operation_id,apply_result=v_result
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status',v_result->>'status',
    'receipt_id',p_receipt_id,'feature_key','lay_on_hands','feature_outcome','healing',
    'healing_amount',v_healing,'healed_amount',v_healed,
    'points_spent',v_receipt.points_spent,'points_remaining',v_current_points-v_receipt.points_spent,
    'target_actor_id',v_receipt.target_actor_id,
    'combat_result',v_result,'resulting_revision',v_result->'resulting_revision'
  );
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_apply_class_feature_rest_v1(
  p_code text,
  p_invite text,
  p_request_id text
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
  v_request_id bigint;
  v_request_data jsonb;
  v_missing integer;
  v_declined integer;
  v_applied boolean;
  v_class text;
  v_level integer;
  v_player public.dnd_players%ROWTYPE;
BEGIN
  IF p_request_id IS NULL OR length(p_request_id) NOT BETWEEN 1 AND 120 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_INVALID';
  END IF;
  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_APPROVED_SHEET_REQUIRED';
  END IF;
  v_class:=lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'));
  IF v_class NOT IN ('fighter','savasci','paladin')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','ignored');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_LEVEL_INVALID';
  END IF;

  -- The request itself is found separately because the stream contains vote and
  -- applied events. Bind it to the authenticated requester's player message.
  SELECT m.id,
         substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb
    INTO v_request_id,v_request_data
    FROM public.dnd_messages m
   WHERE m.room_id=v_room.id AND m.kind='action'
     AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
     AND right(m.content,2)=']]'
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'action'='request'
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'id'=p_request_id
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'requesterId'=m.player_id::text
   ORDER BY m.id DESC LIMIT 1;
  IF v_request_id IS NULL THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_NOT_FOUND'; END IF;
  IF v_request_data->>'kind' NOT IN ('short','long') THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_KIND_INVALID';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.dnd_messages m
     WHERE m.room_id=v_room.id AND m.kind='action' AND right(m.content,2)=']]'
       AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='cancel'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
       AND m.player_id::text=v_request_data->>'requesterId'
  ) THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_CANCELLED'; END IF;

  SELECT count(*)::integer INTO v_missing
    FROM public.dnd_players p
   WHERE p.room_id=v_room.id AND p.role='player'
     AND p.id::text<>v_request_data->>'requesterId'
     AND NOT EXISTS (
       SELECT 1 FROM public.dnd_messages m
        WHERE m.room_id=v_room.id AND m.kind='action' AND m.player_id=p.id
          AND right(m.content,2)=']]'
          AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='approve'
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId'=p.id::text
     );
  SELECT count(*)::integer INTO v_declined
    FROM public.dnd_messages m
   WHERE m.room_id=v_room.id AND m.kind='action' AND right(m.content,2)=']]'
     AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
     AND m.player_id::text=(substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId')
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='decline'
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id;
  IF v_missing>0 OR v_declined>0 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_NOT_UNANIMOUS';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.dnd_messages m
     WHERE m.room_id=v_room.id AND m.kind='action' AND m.player_id=v_member
       AND right(m.content,2)=']]'
       AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='applied'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId'=v_member::text
  ) INTO v_applied;
  IF NOT v_applied THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_PLAYER_NOT_APPLIED'; END IF;

  IF EXISTS (
    SELECT 1 FROM gm_combat.encounters
     WHERE room_id=v_room.id AND status IN ('collecting_initiative','active','paused')
  ) THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_COMBAT_ACTIVE'; END IF;

  IF v_class='paladin' THEN
    IF v_request_data->>'kind'<>'long' THEN
      RETURN jsonb_build_object(
        'status','ignored','feature_key','lay_on_hands',
        'reset_kind','long_rest','rest_request_id',p_request_id
      );
    END IF;

    SELECT * INTO v_player
      FROM public.dnd_players
     WHERE id=v_member AND room_id=v_room.id AND role='player'
     FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_PLAYER_NOT_FOUND'; END IF;

    UPDATE public.dnd_players AS player
       SET character=jsonb_set(
         coalesce(player.character,'{}'::jsonb),
         '{classResources}',
         coalesce(player.character->'classResources','{}'::jsonb) ||
           jsonb_build_object(
             'paladin.lay_on_hands',
             jsonb_build_object('max',v_level*5,'current',v_level*5,'recharge','long_rest')
           ),
         true
       )
     WHERE player.id=v_member AND player.room_id=v_room.id AND player.role='player';

    RETURN jsonb_build_object(
      'status','committed','feature_key','lay_on_hands',
      'points_max',v_level*5,'points_remaining',v_level*5,
      'reset_kind','long_rest','rest_request_id',p_request_id
    );
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,
    source_revision,last_rest_request_id
  ) VALUES (
    v_room.id,v_member,'second_wind',1,1,'short_or_long_rest',
    v_binding.revision,p_request_id
  )
  ON CONFLICT (room_id,member_id,feature_key) DO UPDATE
    SET maximum_uses=1,uses_remaining=1,reset_kind='short_or_long_rest',
        source_revision=EXCLUDED.source_revision,
        last_rest_request_id=EXCLUDED.last_rest_request_id,
        updated_at=clock_timestamp()
  WHERE gm_s02.class_feature_resources.last_rest_request_id
        IS DISTINCT FROM EXCLUDED.last_rest_request_id;

  UPDATE public.dnd_players AS player
     SET character = jsonb_set(
       coalesce(player.character, '{}'::jsonb),
       '{classResources}',
       coalesce(player.character->'classResources', '{}'::jsonb) ||
         jsonb_build_object(
           'fighter.second_wind',
           coalesce(player.character->'classResources'->'fighter.second_wind', '{}'::jsonb) ||
             jsonb_build_object('max',1,'current',1,'recharge','short_or_long_rest')
         ),
       true
     )
   WHERE player.id=v_member
     AND player.room_id=v_room.id
     AND player.role='player';

  RETURN jsonb_build_object('status','committed','feature_key','second_wind',
    'uses_remaining',1,'reset_kind','short_or_long_rest','rest_request_id',p_request_id);
END;
$fn$;

ALTER FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) OWNER TO postgres;
ALTER FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) TO authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

     OR coalesce(v_from_token->>'y','') !~ '^[0-9]+
  p_code text,
  p_invite text,
  p_target_actor_id text,
  p_points_requested integer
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
  v_player public.dnd_players%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_existing gm_s02.lay_on_hands_receipts%ROWTYPE;
  v_resource jsonb;
  v_level integer;
  v_max_points integer;
  v_current_points integer;
  v_healing integer;
  v_target_type text;
  v_receipt_id uuid;
  v_result jsonb;
BEGIN
  IF p_target_actor_id IS NULL OR length(p_target_actor_id) NOT BETWEEN 1 AND 100
     OR p_points_requested IS NULL OR p_points_requested NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;

  -- Serialize receipt preparation with all authoritative V5 combat writes.
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));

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
       NOT IN ('paladin')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_PALADIN_REQUIRED';
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_LEVEL_INVALID';
  END IF;
  v_max_points:=v_level*5;

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_PLAYER_NOT_FOUND';
  END IF;
  v_resource:=v_player.character->'classResources'->'paladin.lay_on_hands';
  IF v_resource IS NULL THEN
    v_current_points:=v_max_points;
    UPDATE public.dnd_players
       SET character=jsonb_set(
         coalesce(character,'{}'::jsonb),
         '{classResources}',
         coalesce(character->'classResources','{}'::jsonb) ||
           jsonb_build_object(
             'paladin.lay_on_hands',
             jsonb_build_object('max',v_max_points,'current',v_max_points,'recharge','long_rest')
           ),
         true
       )
     WHERE id=v_member AND room_id=v_room.id AND role='player';
  ELSE
    IF coalesce(v_resource->>'max','') !~ '^[0-9]+$'
       OR coalesce(v_resource->>'current','') !~ '^[0-9]+$'
       OR (v_resource->>'max')::integer<>v_max_points
       OR (v_resource->>'current')::integer NOT BETWEEN 0 AND v_max_points THEN
      RAISE EXCEPTION 'S02_LAY_ON_HANDS_RESOURCE_INVALID';
    END IF;
    v_current_points:=(v_resource->>'current')::integer;
  END IF;
  IF p_points_requested>v_current_points THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_INSUFFICIENT_POINTS';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;
  IF v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM v_member::text THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_NOT_PLAYERS_TURN';
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter.encounter_id
     AND room_id=v_room.id AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_TURN_ECONOMY_NOT_INITIALIZED'; END IF;

  SELECT * INTO v_existing
    FROM gm_s02.lay_on_hands_receipts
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

  IF v_turn.action_used THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTION_ALREADY_USED';
  END IF;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision
     OR v_actor.hit_points<=0 OR EXISTS (
       SELECT 1
         FROM jsonb_array_elements(
           CASE WHEN jsonb_typeof(v_actor.conditions)='array'
             THEN v_actor.conditions ELSE '[]'::jsonb END
         ) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','stunned','petrified')
     ) THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTOR_CANNOT_ACT';
  END IF;

  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=p_target_actor_id
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_NOT_FOUND'; END IF;
  v_target_type:=lower(coalesce(
    v_target.sheet_snapshot #>> '{statBlock,type}',
    v_target.sheet_snapshot #>> '{statBlock,creatureType}',
    v_target.sheet_snapshot->>'creatureType',
    v_target.sheet_snapshot->>'creature_type',
    ''
  ));
  IF v_target.actor_type='npc' AND
     (v_target_type LIKE '%undead%' OR v_target_type LIKE '%construct%') THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_TYPE_IMMUNE';
  END IF;
  IF v_target.actor_type='npc' AND v_target_type='' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_TYPE_UNKNOWN';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',
      condition.value->>'conditionId',condition.value #>> '{}'))='dead'
  ) THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_DEAD';
  END IF;
  IF v_target.hit_points>=v_target.maximum_hit_points THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_FULL_HP';
  END IF;

  -- The requested amount is only an upper bound. The server spends exactly
  -- the HP actually restored, never points that would exceed missing HP.
  v_healing:=least(p_points_requested,v_current_points,
                   v_target.maximum_hit_points-v_target.hit_points);
  IF v_healing<1 THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_NO_HEALING_NEEDED'; END IF;
  v_receipt_id:=gen_random_uuid();
  v_result:=jsonb_build_object(
    'roll_kind','class_feature',
    'feature_key','lay_on_hands',
    'feature_name','Kutsal Dokunuş',
    'class_level',v_level,
    'points_requested',p_points_requested,
    'points_spent',v_healing,
    'healing_amount',v_healing,
    'encounter_id',v_encounter.encounter_id,
    'encounter_revision',v_encounter.revision,
    'turn_id',v_turn.turn_id,
    'turn_no',v_room.turn_no,
    'sheet_revision',v_binding.revision,
    'source_actor_id',v_member::text,
    'target_actor_id',p_target_actor_id
  );
  INSERT INTO gm_s02.lay_on_hands_receipts(
    id,room_id,member_id,user_id,encounter_id,turn_id,turn_no,
    encounter_revision,sheet_revision,target_actor_id,
    points_requested,points_spent,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_user,v_encounter.encounter_id,
    v_turn.turn_id,v_room.turn_no,v_encounter.revision,v_binding.revision,
    p_target_actor_id,p_points_requested,v_healing,v_result
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (v_room.id,v_room.turn_no,v_member,'roll',
    format('Kutsal Dokunuş · %s Can iyileştirme · Havuzdan %s puan',
      v_healing,v_healing),'party');
  RETURN jsonb_build_object('status','ready','receipt_id',v_receipt_id,'result',v_result);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(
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
  v_receipt gm_s02.lay_on_hands_receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_resource jsonb;
  v_level integer;
  v_max_points integer;
  v_current_points integer;
  v_healing integer;
  v_healed integer;
  v_result jsonb;
  v_target_type text;
  v_conditions jsonb;
  v_target_previous_hp integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_S02_LAY_ON_HANDS_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_user_id IS NULL OR p_member_id IS NULL OR p_command_id IS NULL
     OR p_operation_id IS NULL OR p_request_id IS NULL OR p_receipt_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'V5_S02_LAY_ON_HANDS_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:lay-on-hands:'||p_receipt_id::text,0));

  SELECT * INTO v_receipt
    FROM gm_s02.lay_on_hands_receipts
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.user_id IS DISTINCT FROM p_user_id
     OR v_receipt.encounter_id IS DISTINCT FROM p_encounter_id THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_RECEIPT_NOT_FOUND');
  END IF;
  IF v_receipt.applied_at IS NOT NULL THEN
    IF v_receipt.apply_operation_id IS DISTINCT FROM p_operation_id
       OR v_receipt.apply_result IS NULL THEN
      RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_RECEIPT_ALREADY_APPLIED');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'receipt_id',p_receipt_id,'feature_key','lay_on_hands','feature_outcome','healing',
      'healing_amount',(v_receipt.result->>'healing_amount')::integer,
      'healed_amount',coalesce((v_receipt.apply_result #>> '{receipt,effects,0,healed}')::integer,0),
      'points_spent',v_receipt.points_spent,
      'target_actor_id',v_receipt.target_actor_id,
      'combat_result',v_receipt.apply_result,
      'resulting_revision',v_receipt.apply_result->'resulting_revision'
    );
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND world_id=p_world_id AND campaign_id=p_campaign_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_ENCOUNTER_REVISION_MISMATCH');
  END IF;
  IF v_receipt.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_receipt.turn_no IS DISTINCT FROM (SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id)
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_member_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_TURN_CHANGED');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM p_user_id
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM v_receipt.sheet_revision
     OR lower(coalesce(v_binding.approved_sheet->>'class',''))<>'paladin'
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR (v_binding.approved_sheet->>'level')::integer IS DISTINCT FROM
        (v_receipt.result->>'class_level')::integer
     OR v_receipt.result->>'feature_key'<>'lay_on_hands'
     OR v_receipt.result->>'encounter_id'<>p_encounter_id::text
     OR (v_receipt.result->>'points_spent')::integer IS DISTINCT FROM v_receipt.points_spent
     OR (v_receipt.result->>'healing_amount')::integer IS DISTINCT FROM v_receipt.points_spent THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_CHARACTER_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  v_max_points:=v_level*5;

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=p_member_id AND room_id=p_room_id AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_PLAYER_NOT_FOUND'); END IF;
  v_resource:=v_player.character->'classResources'->'paladin.lay_on_hands';
  IF jsonb_typeof(v_resource) IS DISTINCT FROM 'object'
     OR coalesce(v_resource->>'max','') !~ '^[0-9]+$'
     OR coalesce(v_resource->>'current','') !~ '^[0-9]+$'
     OR (v_resource->>'max')::integer<>v_max_points
     OR (v_resource->>'current')::integer NOT BETWEEN v_receipt.points_spent AND v_max_points THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_RESOURCE_CHANGED');
  END IF;
  v_current_points:=(v_resource->>'current')::integer;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision
     OR v_actor.hit_points<=0 OR EXISTS (
       SELECT 1
         FROM jsonb_array_elements(
           CASE WHEN jsonb_typeof(v_actor.conditions)='array'
             THEN v_actor.conditions ELSE '[]'::jsonb END
         ) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','stunned','petrified')
     ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_ACTOR_CANNOT_ACT');
  END IF;

  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=v_receipt.target_actor_id
   FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points>=v_target.maximum_hit_points THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_INVALID');
  END IF;
  v_target_type:=lower(coalesce(
    v_target.sheet_snapshot #>> '{statBlock,type}',
    v_target.sheet_snapshot #>> '{statBlock,creatureType}',
    v_target.sheet_snapshot->>'creatureType',
    v_target.sheet_snapshot->>'creature_type',''
  ));
  IF v_target.actor_type='npc' AND
     (v_target_type LIKE '%undead%' OR v_target_type LIKE '%construct%' OR v_target_type='') THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_TYPE_INVALID');
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',condition.value #>> '{}'))='dead'
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_DEAD');
  END IF;
  v_target_previous_hp:=v_target.hit_points;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_turn.turn_id IS DISTINCT FROM v_receipt.turn_id OR v_turn.action_used THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_ACTION_UNAVAILABLE');
  END IF;

  v_healing:=v_receipt.points_spent;
  v_result:=public.gm_v5_apply_combat_effects_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    v_encounter.created_by,p_command_id,p_operation_id,p_request_id,
    p_idempotency_key,p_request_digest,
    jsonb_build_array(jsonb_build_object(
      'type','healing','target_actor_id',v_receipt.target_actor_id,
      'source_actor_id',p_member_id::text,'amount',v_healing
    ))
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  -- A creature that regains HP from 0 is no longer unconscious.
  -- Keep the combatant projection and the approved player sheet in sync.
  IF v_target_previous_hp=0
     AND coalesce((v_result #>> '{receipt,effects,0,healed}')::integer,0)>0 THEN
    SELECT coalesce(jsonb_agg(condition.value),'[]'::jsonb)
      INTO v_conditions
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
      ) condition(value)
     WHERE lower(coalesce(condition.value->>'condition_id',
       condition.value->>'conditionId',condition.value #>> '{}'))<>'unconscious';
    UPDATE gm_combat.combatant_states
       SET conditions=v_conditions,state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id
       AND actor_id=v_receipt.target_actor_id;
    IF v_target.actor_type='player' THEN
      UPDATE public.dnd_players
         SET character=jsonb_set(coalesce(character,'{}'::jsonb),'{conditions}',v_conditions,true)
       WHERE id=v_receipt.target_actor_id::uuid AND room_id=p_room_id AND role='player';
      UPDATE gm_s02.bindings
         SET approved_sheet=jsonb_set(coalesce(approved_sheet,'{}'::jsonb),'{conditions}',v_conditions,true)
       WHERE room_id=p_room_id AND member_id=v_receipt.target_actor_id::uuid;
      UPDATE gm_combat.combatant_states
         SET sheet_snapshot=(SELECT approved_sheet FROM gm_s02.bindings
                              WHERE room_id=p_room_id AND member_id=v_receipt.target_actor_id::uuid)
       WHERE room_id=p_room_id AND encounter_id=p_encounter_id
         AND actor_id=v_receipt.target_actor_id;
    END IF;
  END IF;

  UPDATE gm_combat.turn_economy
     SET action_used=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=p_member_id::text;
  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),
       '{classResources}',
       coalesce(character->'classResources','{}'::jsonb) ||
         jsonb_build_object(
           'paladin.lay_on_hands',
           jsonb_build_object(
             'max',v_max_points,'current',v_current_points-v_receipt.points_spent,
             'recharge','long_rest'
           )
         ),
       true
     )
   WHERE id=p_member_id AND room_id=p_room_id AND role='player';

  v_healed:=coalesce((v_result #>> '{receipt,effects,0,healed}')::integer,0);
  UPDATE gm_s02.lay_on_hands_receipts
     SET applied_at=clock_timestamp(),apply_operation_id=p_operation_id,apply_result=v_result
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status',v_result->>'status',
    'receipt_id',p_receipt_id,'feature_key','lay_on_hands','feature_outcome','healing',
    'healing_amount',v_healing,'healed_amount',v_healed,
    'points_spent',v_receipt.points_spent,'points_remaining',v_current_points-v_receipt.points_spent,
    'target_actor_id',v_receipt.target_actor_id,
    'combat_result',v_result,'resulting_revision',v_result->'resulting_revision'
  );
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_apply_class_feature_rest_v1(
  p_code text,
  p_invite text,
  p_request_id text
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
  v_request_id bigint;
  v_request_data jsonb;
  v_missing integer;
  v_declined integer;
  v_applied boolean;
  v_class text;
  v_level integer;
  v_player public.dnd_players%ROWTYPE;
BEGIN
  IF p_request_id IS NULL OR length(p_request_id) NOT BETWEEN 1 AND 120 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_INVALID';
  END IF;
  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_APPROVED_SHEET_REQUIRED';
  END IF;
  v_class:=lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'));
  IF v_class NOT IN ('fighter','savasci','paladin')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','ignored');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_LEVEL_INVALID';
  END IF;

  -- The request itself is found separately because the stream contains vote and
  -- applied events. Bind it to the authenticated requester's player message.
  SELECT m.id,
         substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb
    INTO v_request_id,v_request_data
    FROM public.dnd_messages m
   WHERE m.room_id=v_room.id AND m.kind='action'
     AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
     AND right(m.content,2)=']]'
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'action'='request'
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'id'=p_request_id
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'requesterId'=m.player_id::text
   ORDER BY m.id DESC LIMIT 1;
  IF v_request_id IS NULL THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_NOT_FOUND'; END IF;
  IF v_request_data->>'kind' NOT IN ('short','long') THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_KIND_INVALID';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.dnd_messages m
     WHERE m.room_id=v_room.id AND m.kind='action' AND right(m.content,2)=']]'
       AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='cancel'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
       AND m.player_id::text=v_request_data->>'requesterId'
  ) THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_CANCELLED'; END IF;

  SELECT count(*)::integer INTO v_missing
    FROM public.dnd_players p
   WHERE p.room_id=v_room.id AND p.role='player'
     AND p.id::text<>v_request_data->>'requesterId'
     AND NOT EXISTS (
       SELECT 1 FROM public.dnd_messages m
        WHERE m.room_id=v_room.id AND m.kind='action' AND m.player_id=p.id
          AND right(m.content,2)=']]'
          AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='approve'
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId'=p.id::text
     );
  SELECT count(*)::integer INTO v_declined
    FROM public.dnd_messages m
   WHERE m.room_id=v_room.id AND m.kind='action' AND right(m.content,2)=']]'
     AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
     AND m.player_id::text=(substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId')
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='decline'
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id;
  IF v_missing>0 OR v_declined>0 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_NOT_UNANIMOUS';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.dnd_messages m
     WHERE m.room_id=v_room.id AND m.kind='action' AND m.player_id=v_member
       AND right(m.content,2)=']]'
       AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='applied'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId'=v_member::text
  ) INTO v_applied;
  IF NOT v_applied THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_PLAYER_NOT_APPLIED'; END IF;

  IF EXISTS (
    SELECT 1 FROM gm_combat.encounters
     WHERE room_id=v_room.id AND status IN ('collecting_initiative','active','paused')
  ) THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_COMBAT_ACTIVE'; END IF;

  IF v_class='paladin' THEN
    IF v_request_data->>'kind'<>'long' THEN
      RETURN jsonb_build_object(
        'status','ignored','feature_key','lay_on_hands',
        'reset_kind','long_rest','rest_request_id',p_request_id
      );
    END IF;

    SELECT * INTO v_player
      FROM public.dnd_players
     WHERE id=v_member AND room_id=v_room.id AND role='player'
     FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_PLAYER_NOT_FOUND'; END IF;

    UPDATE public.dnd_players AS player
       SET character=jsonb_set(
         coalesce(player.character,'{}'::jsonb),
         '{classResources}',
         coalesce(player.character->'classResources','{}'::jsonb) ||
           jsonb_build_object(
             'paladin.lay_on_hands',
             jsonb_build_object('max',v_level*5,'current',v_level*5,'recharge','long_rest')
           ),
         true
       )
     WHERE player.id=v_member AND player.room_id=v_room.id AND player.role='player';

    RETURN jsonb_build_object(
      'status','committed','feature_key','lay_on_hands',
      'points_max',v_level*5,'points_remaining',v_level*5,
      'reset_kind','long_rest','rest_request_id',p_request_id
    );
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,
    source_revision,last_rest_request_id
  ) VALUES (
    v_room.id,v_member,'second_wind',1,1,'short_or_long_rest',
    v_binding.revision,p_request_id
  )
  ON CONFLICT (room_id,member_id,feature_key) DO UPDATE
    SET maximum_uses=1,uses_remaining=1,reset_kind='short_or_long_rest',
        source_revision=EXCLUDED.source_revision,
        last_rest_request_id=EXCLUDED.last_rest_request_id,
        updated_at=clock_timestamp()
  WHERE gm_s02.class_feature_resources.last_rest_request_id
        IS DISTINCT FROM EXCLUDED.last_rest_request_id;

  UPDATE public.dnd_players AS player
     SET character = jsonb_set(
       coalesce(player.character, '{}'::jsonb),
       '{classResources}',
       coalesce(player.character->'classResources', '{}'::jsonb) ||
         jsonb_build_object(
           'fighter.second_wind',
           coalesce(player.character->'classResources'->'fighter.second_wind', '{}'::jsonb) ||
             jsonb_build_object('max',1,'current',1,'recharge','short_or_long_rest')
         ),
       true
     )
   WHERE player.id=v_member
     AND player.room_id=v_room.id
     AND player.role='player';

  RETURN jsonb_build_object('status','committed','feature_key','second_wind',
    'uses_remaining',1,'reset_kind','short_or_long_rest','rest_request_id',p_request_id);
END;
$fn$;

ALTER FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) OWNER TO postgres;
ALTER FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) TO authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

     OR coalesce(v_to_token->>'x','') !~ '^[0-9]+
  p_code text,
  p_invite text,
  p_target_actor_id text,
  p_points_requested integer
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
  v_player public.dnd_players%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_existing gm_s02.lay_on_hands_receipts%ROWTYPE;
  v_resource jsonb;
  v_level integer;
  v_max_points integer;
  v_current_points integer;
  v_healing integer;
  v_target_type text;
  v_receipt_id uuid;
  v_result jsonb;
BEGIN
  IF p_target_actor_id IS NULL OR length(p_target_actor_id) NOT BETWEEN 1 AND 100
     OR p_points_requested IS NULL OR p_points_requested NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;

  -- Serialize receipt preparation with all authoritative V5 combat writes.
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));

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
       NOT IN ('paladin')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_PALADIN_REQUIRED';
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_LEVEL_INVALID';
  END IF;
  v_max_points:=v_level*5;

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_PLAYER_NOT_FOUND';
  END IF;
  v_resource:=v_player.character->'classResources'->'paladin.lay_on_hands';
  IF v_resource IS NULL THEN
    v_current_points:=v_max_points;
    UPDATE public.dnd_players
       SET character=jsonb_set(
         coalesce(character,'{}'::jsonb),
         '{classResources}',
         coalesce(character->'classResources','{}'::jsonb) ||
           jsonb_build_object(
             'paladin.lay_on_hands',
             jsonb_build_object('max',v_max_points,'current',v_max_points,'recharge','long_rest')
           ),
         true
       )
     WHERE id=v_member AND room_id=v_room.id AND role='player';
  ELSE
    IF coalesce(v_resource->>'max','') !~ '^[0-9]+$'
       OR coalesce(v_resource->>'current','') !~ '^[0-9]+$'
       OR (v_resource->>'max')::integer<>v_max_points
       OR (v_resource->>'current')::integer NOT BETWEEN 0 AND v_max_points THEN
      RAISE EXCEPTION 'S02_LAY_ON_HANDS_RESOURCE_INVALID';
    END IF;
    v_current_points:=(v_resource->>'current')::integer;
  END IF;
  IF p_points_requested>v_current_points THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_INSUFFICIENT_POINTS';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;
  IF v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM v_member::text THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_NOT_PLAYERS_TURN';
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter.encounter_id
     AND room_id=v_room.id AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_TURN_ECONOMY_NOT_INITIALIZED'; END IF;

  SELECT * INTO v_existing
    FROM gm_s02.lay_on_hands_receipts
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

  IF v_turn.action_used THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTION_ALREADY_USED';
  END IF;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision
     OR v_actor.hit_points<=0 OR EXISTS (
       SELECT 1
         FROM jsonb_array_elements(
           CASE WHEN jsonb_typeof(v_actor.conditions)='array'
             THEN v_actor.conditions ELSE '[]'::jsonb END
         ) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','stunned','petrified')
     ) THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTOR_CANNOT_ACT';
  END IF;

  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=p_target_actor_id
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_NOT_FOUND'; END IF;
  v_target_type:=lower(coalesce(
    v_target.sheet_snapshot #>> '{statBlock,type}',
    v_target.sheet_snapshot #>> '{statBlock,creatureType}',
    v_target.sheet_snapshot->>'creatureType',
    v_target.sheet_snapshot->>'creature_type',
    ''
  ));
  IF v_target.actor_type='npc' AND
     (v_target_type LIKE '%undead%' OR v_target_type LIKE '%construct%') THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_TYPE_IMMUNE';
  END IF;
  IF v_target.actor_type='npc' AND v_target_type='' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_TYPE_UNKNOWN';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',
      condition.value->>'conditionId',condition.value #>> '{}'))='dead'
  ) THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_DEAD';
  END IF;
  IF v_target.hit_points>=v_target.maximum_hit_points THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_FULL_HP';
  END IF;

  -- The requested amount is only an upper bound. The server spends exactly
  -- the HP actually restored, never points that would exceed missing HP.
  v_healing:=least(p_points_requested,v_current_points,
                   v_target.maximum_hit_points-v_target.hit_points);
  IF v_healing<1 THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_NO_HEALING_NEEDED'; END IF;
  v_receipt_id:=gen_random_uuid();
  v_result:=jsonb_build_object(
    'roll_kind','class_feature',
    'feature_key','lay_on_hands',
    'feature_name','Kutsal Dokunuş',
    'class_level',v_level,
    'points_requested',p_points_requested,
    'points_spent',v_healing,
    'healing_amount',v_healing,
    'encounter_id',v_encounter.encounter_id,
    'encounter_revision',v_encounter.revision,
    'turn_id',v_turn.turn_id,
    'turn_no',v_room.turn_no,
    'sheet_revision',v_binding.revision,
    'source_actor_id',v_member::text,
    'target_actor_id',p_target_actor_id
  );
  INSERT INTO gm_s02.lay_on_hands_receipts(
    id,room_id,member_id,user_id,encounter_id,turn_id,turn_no,
    encounter_revision,sheet_revision,target_actor_id,
    points_requested,points_spent,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_user,v_encounter.encounter_id,
    v_turn.turn_id,v_room.turn_no,v_encounter.revision,v_binding.revision,
    p_target_actor_id,p_points_requested,v_healing,v_result
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (v_room.id,v_room.turn_no,v_member,'roll',
    format('Kutsal Dokunuş · %s Can iyileştirme · Havuzdan %s puan',
      v_healing,v_healing),'party');
  RETURN jsonb_build_object('status','ready','receipt_id',v_receipt_id,'result',v_result);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(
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
  v_receipt gm_s02.lay_on_hands_receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_resource jsonb;
  v_level integer;
  v_max_points integer;
  v_current_points integer;
  v_healing integer;
  v_healed integer;
  v_result jsonb;
  v_target_type text;
  v_conditions jsonb;
  v_target_previous_hp integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_S02_LAY_ON_HANDS_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_user_id IS NULL OR p_member_id IS NULL OR p_command_id IS NULL
     OR p_operation_id IS NULL OR p_request_id IS NULL OR p_receipt_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'V5_S02_LAY_ON_HANDS_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:lay-on-hands:'||p_receipt_id::text,0));

  SELECT * INTO v_receipt
    FROM gm_s02.lay_on_hands_receipts
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.user_id IS DISTINCT FROM p_user_id
     OR v_receipt.encounter_id IS DISTINCT FROM p_encounter_id THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_RECEIPT_NOT_FOUND');
  END IF;
  IF v_receipt.applied_at IS NOT NULL THEN
    IF v_receipt.apply_operation_id IS DISTINCT FROM p_operation_id
       OR v_receipt.apply_result IS NULL THEN
      RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_RECEIPT_ALREADY_APPLIED');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'receipt_id',p_receipt_id,'feature_key','lay_on_hands','feature_outcome','healing',
      'healing_amount',(v_receipt.result->>'healing_amount')::integer,
      'healed_amount',coalesce((v_receipt.apply_result #>> '{receipt,effects,0,healed}')::integer,0),
      'points_spent',v_receipt.points_spent,
      'target_actor_id',v_receipt.target_actor_id,
      'combat_result',v_receipt.apply_result,
      'resulting_revision',v_receipt.apply_result->'resulting_revision'
    );
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND world_id=p_world_id AND campaign_id=p_campaign_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_ENCOUNTER_REVISION_MISMATCH');
  END IF;
  IF v_receipt.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_receipt.turn_no IS DISTINCT FROM (SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id)
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_member_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_TURN_CHANGED');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM p_user_id
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM v_receipt.sheet_revision
     OR lower(coalesce(v_binding.approved_sheet->>'class',''))<>'paladin'
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR (v_binding.approved_sheet->>'level')::integer IS DISTINCT FROM
        (v_receipt.result->>'class_level')::integer
     OR v_receipt.result->>'feature_key'<>'lay_on_hands'
     OR v_receipt.result->>'encounter_id'<>p_encounter_id::text
     OR (v_receipt.result->>'points_spent')::integer IS DISTINCT FROM v_receipt.points_spent
     OR (v_receipt.result->>'healing_amount')::integer IS DISTINCT FROM v_receipt.points_spent THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_CHARACTER_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  v_max_points:=v_level*5;

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=p_member_id AND room_id=p_room_id AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_PLAYER_NOT_FOUND'); END IF;
  v_resource:=v_player.character->'classResources'->'paladin.lay_on_hands';
  IF jsonb_typeof(v_resource) IS DISTINCT FROM 'object'
     OR coalesce(v_resource->>'max','') !~ '^[0-9]+$'
     OR coalesce(v_resource->>'current','') !~ '^[0-9]+$'
     OR (v_resource->>'max')::integer<>v_max_points
     OR (v_resource->>'current')::integer NOT BETWEEN v_receipt.points_spent AND v_max_points THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_RESOURCE_CHANGED');
  END IF;
  v_current_points:=(v_resource->>'current')::integer;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision
     OR v_actor.hit_points<=0 OR EXISTS (
       SELECT 1
         FROM jsonb_array_elements(
           CASE WHEN jsonb_typeof(v_actor.conditions)='array'
             THEN v_actor.conditions ELSE '[]'::jsonb END
         ) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','stunned','petrified')
     ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_ACTOR_CANNOT_ACT');
  END IF;

  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=v_receipt.target_actor_id
   FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points>=v_target.maximum_hit_points THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_INVALID');
  END IF;
  v_target_type:=lower(coalesce(
    v_target.sheet_snapshot #>> '{statBlock,type}',
    v_target.sheet_snapshot #>> '{statBlock,creatureType}',
    v_target.sheet_snapshot->>'creatureType',
    v_target.sheet_snapshot->>'creature_type',''
  ));
  IF v_target.actor_type='npc' AND
     (v_target_type LIKE '%undead%' OR v_target_type LIKE '%construct%' OR v_target_type='') THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_TYPE_INVALID');
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',condition.value #>> '{}'))='dead'
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_DEAD');
  END IF;
  v_target_previous_hp:=v_target.hit_points;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_turn.turn_id IS DISTINCT FROM v_receipt.turn_id OR v_turn.action_used THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_ACTION_UNAVAILABLE');
  END IF;

  v_healing:=v_receipt.points_spent;
  v_result:=public.gm_v5_apply_combat_effects_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    v_encounter.created_by,p_command_id,p_operation_id,p_request_id,
    p_idempotency_key,p_request_digest,
    jsonb_build_array(jsonb_build_object(
      'type','healing','target_actor_id',v_receipt.target_actor_id,
      'source_actor_id',p_member_id::text,'amount',v_healing
    ))
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  -- A creature that regains HP from 0 is no longer unconscious.
  -- Keep the combatant projection and the approved player sheet in sync.
  IF v_target_previous_hp=0
     AND coalesce((v_result #>> '{receipt,effects,0,healed}')::integer,0)>0 THEN
    SELECT coalesce(jsonb_agg(condition.value),'[]'::jsonb)
      INTO v_conditions
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
      ) condition(value)
     WHERE lower(coalesce(condition.value->>'condition_id',
       condition.value->>'conditionId',condition.value #>> '{}'))<>'unconscious';
    UPDATE gm_combat.combatant_states
       SET conditions=v_conditions,state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id
       AND actor_id=v_receipt.target_actor_id;
    IF v_target.actor_type='player' THEN
      UPDATE public.dnd_players
         SET character=jsonb_set(coalesce(character,'{}'::jsonb),'{conditions}',v_conditions,true)
       WHERE id=v_receipt.target_actor_id::uuid AND room_id=p_room_id AND role='player';
      UPDATE gm_s02.bindings
         SET approved_sheet=jsonb_set(coalesce(approved_sheet,'{}'::jsonb),'{conditions}',v_conditions,true)
       WHERE room_id=p_room_id AND member_id=v_receipt.target_actor_id::uuid;
      UPDATE gm_combat.combatant_states
         SET sheet_snapshot=(SELECT approved_sheet FROM gm_s02.bindings
                              WHERE room_id=p_room_id AND member_id=v_receipt.target_actor_id::uuid)
       WHERE room_id=p_room_id AND encounter_id=p_encounter_id
         AND actor_id=v_receipt.target_actor_id;
    END IF;
  END IF;

  UPDATE gm_combat.turn_economy
     SET action_used=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=p_member_id::text;
  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),
       '{classResources}',
       coalesce(character->'classResources','{}'::jsonb) ||
         jsonb_build_object(
           'paladin.lay_on_hands',
           jsonb_build_object(
             'max',v_max_points,'current',v_current_points-v_receipt.points_spent,
             'recharge','long_rest'
           )
         ),
       true
     )
   WHERE id=p_member_id AND room_id=p_room_id AND role='player';

  v_healed:=coalesce((v_result #>> '{receipt,effects,0,healed}')::integer,0);
  UPDATE gm_s02.lay_on_hands_receipts
     SET applied_at=clock_timestamp(),apply_operation_id=p_operation_id,apply_result=v_result
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status',v_result->>'status',
    'receipt_id',p_receipt_id,'feature_key','lay_on_hands','feature_outcome','healing',
    'healing_amount',v_healing,'healed_amount',v_healed,
    'points_spent',v_receipt.points_spent,'points_remaining',v_current_points-v_receipt.points_spent,
    'target_actor_id',v_receipt.target_actor_id,
    'combat_result',v_result,'resulting_revision',v_result->'resulting_revision'
  );
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_apply_class_feature_rest_v1(
  p_code text,
  p_invite text,
  p_request_id text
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
  v_request_id bigint;
  v_request_data jsonb;
  v_missing integer;
  v_declined integer;
  v_applied boolean;
  v_class text;
  v_level integer;
  v_player public.dnd_players%ROWTYPE;
BEGIN
  IF p_request_id IS NULL OR length(p_request_id) NOT BETWEEN 1 AND 120 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_INVALID';
  END IF;
  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_APPROVED_SHEET_REQUIRED';
  END IF;
  v_class:=lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'));
  IF v_class NOT IN ('fighter','savasci','paladin')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','ignored');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_LEVEL_INVALID';
  END IF;

  -- The request itself is found separately because the stream contains vote and
  -- applied events. Bind it to the authenticated requester's player message.
  SELECT m.id,
         substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb
    INTO v_request_id,v_request_data
    FROM public.dnd_messages m
   WHERE m.room_id=v_room.id AND m.kind='action'
     AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
     AND right(m.content,2)=']]'
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'action'='request'
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'id'=p_request_id
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'requesterId'=m.player_id::text
   ORDER BY m.id DESC LIMIT 1;
  IF v_request_id IS NULL THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_NOT_FOUND'; END IF;
  IF v_request_data->>'kind' NOT IN ('short','long') THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_KIND_INVALID';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.dnd_messages m
     WHERE m.room_id=v_room.id AND m.kind='action' AND right(m.content,2)=']]'
       AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='cancel'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
       AND m.player_id::text=v_request_data->>'requesterId'
  ) THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_CANCELLED'; END IF;

  SELECT count(*)::integer INTO v_missing
    FROM public.dnd_players p
   WHERE p.room_id=v_room.id AND p.role='player'
     AND p.id::text<>v_request_data->>'requesterId'
     AND NOT EXISTS (
       SELECT 1 FROM public.dnd_messages m
        WHERE m.room_id=v_room.id AND m.kind='action' AND m.player_id=p.id
          AND right(m.content,2)=']]'
          AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='approve'
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId'=p.id::text
     );
  SELECT count(*)::integer INTO v_declined
    FROM public.dnd_messages m
   WHERE m.room_id=v_room.id AND m.kind='action' AND right(m.content,2)=']]'
     AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
     AND m.player_id::text=(substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId')
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='decline'
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id;
  IF v_missing>0 OR v_declined>0 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_NOT_UNANIMOUS';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.dnd_messages m
     WHERE m.room_id=v_room.id AND m.kind='action' AND m.player_id=v_member
       AND right(m.content,2)=']]'
       AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='applied'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId'=v_member::text
  ) INTO v_applied;
  IF NOT v_applied THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_PLAYER_NOT_APPLIED'; END IF;

  IF EXISTS (
    SELECT 1 FROM gm_combat.encounters
     WHERE room_id=v_room.id AND status IN ('collecting_initiative','active','paused')
  ) THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_COMBAT_ACTIVE'; END IF;

  IF v_class='paladin' THEN
    IF v_request_data->>'kind'<>'long' THEN
      RETURN jsonb_build_object(
        'status','ignored','feature_key','lay_on_hands',
        'reset_kind','long_rest','rest_request_id',p_request_id
      );
    END IF;

    SELECT * INTO v_player
      FROM public.dnd_players
     WHERE id=v_member AND room_id=v_room.id AND role='player'
     FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_PLAYER_NOT_FOUND'; END IF;

    UPDATE public.dnd_players AS player
       SET character=jsonb_set(
         coalesce(player.character,'{}'::jsonb),
         '{classResources}',
         coalesce(player.character->'classResources','{}'::jsonb) ||
           jsonb_build_object(
             'paladin.lay_on_hands',
             jsonb_build_object('max',v_level*5,'current',v_level*5,'recharge','long_rest')
           ),
         true
       )
     WHERE player.id=v_member AND player.room_id=v_room.id AND player.role='player';

    RETURN jsonb_build_object(
      'status','committed','feature_key','lay_on_hands',
      'points_max',v_level*5,'points_remaining',v_level*5,
      'reset_kind','long_rest','rest_request_id',p_request_id
    );
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,
    source_revision,last_rest_request_id
  ) VALUES (
    v_room.id,v_member,'second_wind',1,1,'short_or_long_rest',
    v_binding.revision,p_request_id
  )
  ON CONFLICT (room_id,member_id,feature_key) DO UPDATE
    SET maximum_uses=1,uses_remaining=1,reset_kind='short_or_long_rest',
        source_revision=EXCLUDED.source_revision,
        last_rest_request_id=EXCLUDED.last_rest_request_id,
        updated_at=clock_timestamp()
  WHERE gm_s02.class_feature_resources.last_rest_request_id
        IS DISTINCT FROM EXCLUDED.last_rest_request_id;

  UPDATE public.dnd_players AS player
     SET character = jsonb_set(
       coalesce(player.character, '{}'::jsonb),
       '{classResources}',
       coalesce(player.character->'classResources', '{}'::jsonb) ||
         jsonb_build_object(
           'fighter.second_wind',
           coalesce(player.character->'classResources'->'fighter.second_wind', '{}'::jsonb) ||
             jsonb_build_object('max',1,'current',1,'recharge','short_or_long_rest')
         ),
       true
     )
   WHERE player.id=v_member
     AND player.room_id=v_room.id
     AND player.role='player';

  RETURN jsonb_build_object('status','committed','feature_key','second_wind',
    'uses_remaining',1,'reset_kind','short_or_long_rest','rest_request_id',p_request_id);
END;
$fn$;

ALTER FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) OWNER TO postgres;
ALTER FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) TO authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

     OR coalesce(v_to_token->>'y','') !~ '^[0-9]+
  p_code text,
  p_invite text,
  p_target_actor_id text,
  p_points_requested integer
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
  v_player public.dnd_players%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_existing gm_s02.lay_on_hands_receipts%ROWTYPE;
  v_resource jsonb;
  v_level integer;
  v_max_points integer;
  v_current_points integer;
  v_healing integer;
  v_target_type text;
  v_receipt_id uuid;
  v_result jsonb;
BEGIN
  IF p_target_actor_id IS NULL OR length(p_target_actor_id) NOT BETWEEN 1 AND 100
     OR p_points_requested IS NULL OR p_points_requested NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;

  -- Serialize receipt preparation with all authoritative V5 combat writes.
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));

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
       NOT IN ('paladin')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_PALADIN_REQUIRED';
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_LEVEL_INVALID';
  END IF;
  v_max_points:=v_level*5;

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_PLAYER_NOT_FOUND';
  END IF;
  v_resource:=v_player.character->'classResources'->'paladin.lay_on_hands';
  IF v_resource IS NULL THEN
    v_current_points:=v_max_points;
    UPDATE public.dnd_players
       SET character=jsonb_set(
         coalesce(character,'{}'::jsonb),
         '{classResources}',
         coalesce(character->'classResources','{}'::jsonb) ||
           jsonb_build_object(
             'paladin.lay_on_hands',
             jsonb_build_object('max',v_max_points,'current',v_max_points,'recharge','long_rest')
           ),
         true
       )
     WHERE id=v_member AND room_id=v_room.id AND role='player';
  ELSE
    IF coalesce(v_resource->>'max','') !~ '^[0-9]+$'
       OR coalesce(v_resource->>'current','') !~ '^[0-9]+$'
       OR (v_resource->>'max')::integer<>v_max_points
       OR (v_resource->>'current')::integer NOT BETWEEN 0 AND v_max_points THEN
      RAISE EXCEPTION 'S02_LAY_ON_HANDS_RESOURCE_INVALID';
    END IF;
    v_current_points:=(v_resource->>'current')::integer;
  END IF;
  IF p_points_requested>v_current_points THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_INSUFFICIENT_POINTS';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;
  IF v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM v_member::text THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_NOT_PLAYERS_TURN';
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter.encounter_id
     AND room_id=v_room.id AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_TURN_ECONOMY_NOT_INITIALIZED'; END IF;

  SELECT * INTO v_existing
    FROM gm_s02.lay_on_hands_receipts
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

  IF v_turn.action_used THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTION_ALREADY_USED';
  END IF;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision
     OR v_actor.hit_points<=0 OR EXISTS (
       SELECT 1
         FROM jsonb_array_elements(
           CASE WHEN jsonb_typeof(v_actor.conditions)='array'
             THEN v_actor.conditions ELSE '[]'::jsonb END
         ) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','stunned','petrified')
     ) THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTOR_CANNOT_ACT';
  END IF;

  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=p_target_actor_id
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_NOT_FOUND'; END IF;
  v_target_type:=lower(coalesce(
    v_target.sheet_snapshot #>> '{statBlock,type}',
    v_target.sheet_snapshot #>> '{statBlock,creatureType}',
    v_target.sheet_snapshot->>'creatureType',
    v_target.sheet_snapshot->>'creature_type',
    ''
  ));
  IF v_target.actor_type='npc' AND
     (v_target_type LIKE '%undead%' OR v_target_type LIKE '%construct%') THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_TYPE_IMMUNE';
  END IF;
  IF v_target.actor_type='npc' AND v_target_type='' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_TYPE_UNKNOWN';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',
      condition.value->>'conditionId',condition.value #>> '{}'))='dead'
  ) THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_DEAD';
  END IF;
  IF v_target.hit_points>=v_target.maximum_hit_points THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_FULL_HP';
  END IF;

  -- The requested amount is only an upper bound. The server spends exactly
  -- the HP actually restored, never points that would exceed missing HP.
  v_healing:=least(p_points_requested,v_current_points,
                   v_target.maximum_hit_points-v_target.hit_points);
  IF v_healing<1 THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_NO_HEALING_NEEDED'; END IF;
  v_receipt_id:=gen_random_uuid();
  v_result:=jsonb_build_object(
    'roll_kind','class_feature',
    'feature_key','lay_on_hands',
    'feature_name','Kutsal Dokunuş',
    'class_level',v_level,
    'points_requested',p_points_requested,
    'points_spent',v_healing,
    'healing_amount',v_healing,
    'encounter_id',v_encounter.encounter_id,
    'encounter_revision',v_encounter.revision,
    'turn_id',v_turn.turn_id,
    'turn_no',v_room.turn_no,
    'sheet_revision',v_binding.revision,
    'source_actor_id',v_member::text,
    'target_actor_id',p_target_actor_id
  );
  INSERT INTO gm_s02.lay_on_hands_receipts(
    id,room_id,member_id,user_id,encounter_id,turn_id,turn_no,
    encounter_revision,sheet_revision,target_actor_id,
    points_requested,points_spent,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_user,v_encounter.encounter_id,
    v_turn.turn_id,v_room.turn_no,v_encounter.revision,v_binding.revision,
    p_target_actor_id,p_points_requested,v_healing,v_result
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (v_room.id,v_room.turn_no,v_member,'roll',
    format('Kutsal Dokunuş · %s Can iyileştirme · Havuzdan %s puan',
      v_healing,v_healing),'party');
  RETURN jsonb_build_object('status','ready','receipt_id',v_receipt_id,'result',v_result);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(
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
  v_receipt gm_s02.lay_on_hands_receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_resource jsonb;
  v_level integer;
  v_max_points integer;
  v_current_points integer;
  v_healing integer;
  v_healed integer;
  v_result jsonb;
  v_target_type text;
  v_conditions jsonb;
  v_target_previous_hp integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_S02_LAY_ON_HANDS_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_user_id IS NULL OR p_member_id IS NULL OR p_command_id IS NULL
     OR p_operation_id IS NULL OR p_request_id IS NULL OR p_receipt_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'V5_S02_LAY_ON_HANDS_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:lay-on-hands:'||p_receipt_id::text,0));

  SELECT * INTO v_receipt
    FROM gm_s02.lay_on_hands_receipts
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.user_id IS DISTINCT FROM p_user_id
     OR v_receipt.encounter_id IS DISTINCT FROM p_encounter_id THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_RECEIPT_NOT_FOUND');
  END IF;
  IF v_receipt.applied_at IS NOT NULL THEN
    IF v_receipt.apply_operation_id IS DISTINCT FROM p_operation_id
       OR v_receipt.apply_result IS NULL THEN
      RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_RECEIPT_ALREADY_APPLIED');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'receipt_id',p_receipt_id,'feature_key','lay_on_hands','feature_outcome','healing',
      'healing_amount',(v_receipt.result->>'healing_amount')::integer,
      'healed_amount',coalesce((v_receipt.apply_result #>> '{receipt,effects,0,healed}')::integer,0),
      'points_spent',v_receipt.points_spent,
      'target_actor_id',v_receipt.target_actor_id,
      'combat_result',v_receipt.apply_result,
      'resulting_revision',v_receipt.apply_result->'resulting_revision'
    );
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND world_id=p_world_id AND campaign_id=p_campaign_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_ENCOUNTER_REVISION_MISMATCH');
  END IF;
  IF v_receipt.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_receipt.turn_no IS DISTINCT FROM (SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id)
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_member_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_TURN_CHANGED');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM p_user_id
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM v_receipt.sheet_revision
     OR lower(coalesce(v_binding.approved_sheet->>'class',''))<>'paladin'
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR (v_binding.approved_sheet->>'level')::integer IS DISTINCT FROM
        (v_receipt.result->>'class_level')::integer
     OR v_receipt.result->>'feature_key'<>'lay_on_hands'
     OR v_receipt.result->>'encounter_id'<>p_encounter_id::text
     OR (v_receipt.result->>'points_spent')::integer IS DISTINCT FROM v_receipt.points_spent
     OR (v_receipt.result->>'healing_amount')::integer IS DISTINCT FROM v_receipt.points_spent THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_CHARACTER_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  v_max_points:=v_level*5;

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=p_member_id AND room_id=p_room_id AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_PLAYER_NOT_FOUND'); END IF;
  v_resource:=v_player.character->'classResources'->'paladin.lay_on_hands';
  IF jsonb_typeof(v_resource) IS DISTINCT FROM 'object'
     OR coalesce(v_resource->>'max','') !~ '^[0-9]+$'
     OR coalesce(v_resource->>'current','') !~ '^[0-9]+$'
     OR (v_resource->>'max')::integer<>v_max_points
     OR (v_resource->>'current')::integer NOT BETWEEN v_receipt.points_spent AND v_max_points THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_RESOURCE_CHANGED');
  END IF;
  v_current_points:=(v_resource->>'current')::integer;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision
     OR v_actor.hit_points<=0 OR EXISTS (
       SELECT 1
         FROM jsonb_array_elements(
           CASE WHEN jsonb_typeof(v_actor.conditions)='array'
             THEN v_actor.conditions ELSE '[]'::jsonb END
         ) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','stunned','petrified')
     ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_ACTOR_CANNOT_ACT');
  END IF;

  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=v_receipt.target_actor_id
   FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points>=v_target.maximum_hit_points THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_INVALID');
  END IF;
  v_target_type:=lower(coalesce(
    v_target.sheet_snapshot #>> '{statBlock,type}',
    v_target.sheet_snapshot #>> '{statBlock,creatureType}',
    v_target.sheet_snapshot->>'creatureType',
    v_target.sheet_snapshot->>'creature_type',''
  ));
  IF v_target.actor_type='npc' AND
     (v_target_type LIKE '%undead%' OR v_target_type LIKE '%construct%' OR v_target_type='') THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_TYPE_INVALID');
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',condition.value #>> '{}'))='dead'
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_DEAD');
  END IF;
  v_target_previous_hp:=v_target.hit_points;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_turn.turn_id IS DISTINCT FROM v_receipt.turn_id OR v_turn.action_used THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_ACTION_UNAVAILABLE');
  END IF;

  v_healing:=v_receipt.points_spent;
  v_result:=public.gm_v5_apply_combat_effects_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    v_encounter.created_by,p_command_id,p_operation_id,p_request_id,
    p_idempotency_key,p_request_digest,
    jsonb_build_array(jsonb_build_object(
      'type','healing','target_actor_id',v_receipt.target_actor_id,
      'source_actor_id',p_member_id::text,'amount',v_healing
    ))
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  -- A creature that regains HP from 0 is no longer unconscious.
  -- Keep the combatant projection and the approved player sheet in sync.
  IF v_target_previous_hp=0
     AND coalesce((v_result #>> '{receipt,effects,0,healed}')::integer,0)>0 THEN
    SELECT coalesce(jsonb_agg(condition.value),'[]'::jsonb)
      INTO v_conditions
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
      ) condition(value)
     WHERE lower(coalesce(condition.value->>'condition_id',
       condition.value->>'conditionId',condition.value #>> '{}'))<>'unconscious';
    UPDATE gm_combat.combatant_states
       SET conditions=v_conditions,state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id
       AND actor_id=v_receipt.target_actor_id;
    IF v_target.actor_type='player' THEN
      UPDATE public.dnd_players
         SET character=jsonb_set(coalesce(character,'{}'::jsonb),'{conditions}',v_conditions,true)
       WHERE id=v_receipt.target_actor_id::uuid AND room_id=p_room_id AND role='player';
      UPDATE gm_s02.bindings
         SET approved_sheet=jsonb_set(coalesce(approved_sheet,'{}'::jsonb),'{conditions}',v_conditions,true)
       WHERE room_id=p_room_id AND member_id=v_receipt.target_actor_id::uuid;
      UPDATE gm_combat.combatant_states
         SET sheet_snapshot=(SELECT approved_sheet FROM gm_s02.bindings
                              WHERE room_id=p_room_id AND member_id=v_receipt.target_actor_id::uuid)
       WHERE room_id=p_room_id AND encounter_id=p_encounter_id
         AND actor_id=v_receipt.target_actor_id;
    END IF;
  END IF;

  UPDATE gm_combat.turn_economy
     SET action_used=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=p_member_id::text;
  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),
       '{classResources}',
       coalesce(character->'classResources','{}'::jsonb) ||
         jsonb_build_object(
           'paladin.lay_on_hands',
           jsonb_build_object(
             'max',v_max_points,'current',v_current_points-v_receipt.points_spent,
             'recharge','long_rest'
           )
         ),
       true
     )
   WHERE id=p_member_id AND room_id=p_room_id AND role='player';

  v_healed:=coalesce((v_result #>> '{receipt,effects,0,healed}')::integer,0);
  UPDATE gm_s02.lay_on_hands_receipts
     SET applied_at=clock_timestamp(),apply_operation_id=p_operation_id,apply_result=v_result
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status',v_result->>'status',
    'receipt_id',p_receipt_id,'feature_key','lay_on_hands','feature_outcome','healing',
    'healing_amount',v_healing,'healed_amount',v_healed,
    'points_spent',v_receipt.points_spent,'points_remaining',v_current_points-v_receipt.points_spent,
    'target_actor_id',v_receipt.target_actor_id,
    'combat_result',v_result,'resulting_revision',v_result->'resulting_revision'
  );
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_apply_class_feature_rest_v1(
  p_code text,
  p_invite text,
  p_request_id text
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
  v_request_id bigint;
  v_request_data jsonb;
  v_missing integer;
  v_declined integer;
  v_applied boolean;
  v_class text;
  v_level integer;
  v_player public.dnd_players%ROWTYPE;
BEGIN
  IF p_request_id IS NULL OR length(p_request_id) NOT BETWEEN 1 AND 120 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_INVALID';
  END IF;
  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_APPROVED_SHEET_REQUIRED';
  END IF;
  v_class:=lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'));
  IF v_class NOT IN ('fighter','savasci','paladin')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','ignored');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_LEVEL_INVALID';
  END IF;

  -- The request itself is found separately because the stream contains vote and
  -- applied events. Bind it to the authenticated requester's player message.
  SELECT m.id,
         substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb
    INTO v_request_id,v_request_data
    FROM public.dnd_messages m
   WHERE m.room_id=v_room.id AND m.kind='action'
     AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
     AND right(m.content,2)=']]'
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'action'='request'
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'id'=p_request_id
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'requesterId'=m.player_id::text
   ORDER BY m.id DESC LIMIT 1;
  IF v_request_id IS NULL THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_NOT_FOUND'; END IF;
  IF v_request_data->>'kind' NOT IN ('short','long') THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_KIND_INVALID';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.dnd_messages m
     WHERE m.room_id=v_room.id AND m.kind='action' AND right(m.content,2)=']]'
       AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='cancel'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
       AND m.player_id::text=v_request_data->>'requesterId'
  ) THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_CANCELLED'; END IF;

  SELECT count(*)::integer INTO v_missing
    FROM public.dnd_players p
   WHERE p.room_id=v_room.id AND p.role='player'
     AND p.id::text<>v_request_data->>'requesterId'
     AND NOT EXISTS (
       SELECT 1 FROM public.dnd_messages m
        WHERE m.room_id=v_room.id AND m.kind='action' AND m.player_id=p.id
          AND right(m.content,2)=']]'
          AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='approve'
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId'=p.id::text
     );
  SELECT count(*)::integer INTO v_declined
    FROM public.dnd_messages m
   WHERE m.room_id=v_room.id AND m.kind='action' AND right(m.content,2)=']]'
     AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
     AND m.player_id::text=(substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId')
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='decline'
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id;
  IF v_missing>0 OR v_declined>0 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_NOT_UNANIMOUS';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.dnd_messages m
     WHERE m.room_id=v_room.id AND m.kind='action' AND m.player_id=v_member
       AND right(m.content,2)=']]'
       AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='applied'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId'=v_member::text
  ) INTO v_applied;
  IF NOT v_applied THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_PLAYER_NOT_APPLIED'; END IF;

  IF EXISTS (
    SELECT 1 FROM gm_combat.encounters
     WHERE room_id=v_room.id AND status IN ('collecting_initiative','active','paused')
  ) THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_COMBAT_ACTIVE'; END IF;

  IF v_class='paladin' THEN
    IF v_request_data->>'kind'<>'long' THEN
      RETURN jsonb_build_object(
        'status','ignored','feature_key','lay_on_hands',
        'reset_kind','long_rest','rest_request_id',p_request_id
      );
    END IF;

    SELECT * INTO v_player
      FROM public.dnd_players
     WHERE id=v_member AND room_id=v_room.id AND role='player'
     FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_PLAYER_NOT_FOUND'; END IF;

    UPDATE public.dnd_players AS player
       SET character=jsonb_set(
         coalesce(player.character,'{}'::jsonb),
         '{classResources}',
         coalesce(player.character->'classResources','{}'::jsonb) ||
           jsonb_build_object(
             'paladin.lay_on_hands',
             jsonb_build_object('max',v_level*5,'current',v_level*5,'recharge','long_rest')
           ),
         true
       )
     WHERE player.id=v_member AND player.room_id=v_room.id AND player.role='player';

    RETURN jsonb_build_object(
      'status','committed','feature_key','lay_on_hands',
      'points_max',v_level*5,'points_remaining',v_level*5,
      'reset_kind','long_rest','rest_request_id',p_request_id
    );
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,
    source_revision,last_rest_request_id
  ) VALUES (
    v_room.id,v_member,'second_wind',1,1,'short_or_long_rest',
    v_binding.revision,p_request_id
  )
  ON CONFLICT (room_id,member_id,feature_key) DO UPDATE
    SET maximum_uses=1,uses_remaining=1,reset_kind='short_or_long_rest',
        source_revision=EXCLUDED.source_revision,
        last_rest_request_id=EXCLUDED.last_rest_request_id,
        updated_at=clock_timestamp()
  WHERE gm_s02.class_feature_resources.last_rest_request_id
        IS DISTINCT FROM EXCLUDED.last_rest_request_id;

  UPDATE public.dnd_players AS player
     SET character = jsonb_set(
       coalesce(player.character, '{}'::jsonb),
       '{classResources}',
       coalesce(player.character->'classResources', '{}'::jsonb) ||
         jsonb_build_object(
           'fighter.second_wind',
           coalesce(player.character->'classResources'->'fighter.second_wind', '{}'::jsonb) ||
             jsonb_build_object('max',1,'current',1,'recharge','short_or_long_rest')
         ),
       true
     )
   WHERE player.id=v_member
     AND player.room_id=v_room.id
     AND player.role='player';

  RETURN jsonb_build_object('status','committed','feature_key','second_wind',
    'uses_remaining',1,'reset_kind','short_or_long_rest','rest_request_id',p_request_id);
END;
$fn$;

ALTER FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) OWNER TO postgres;
ALTER FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) TO authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
    RETURN jsonb_build_object('status','scene_token_geometry_invalid','scene_revision',v_scene.revision);
  END IF;

  SELECT * INTO v_from_state
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_from_actor_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','from_combatant_not_found'); END IF;
  SELECT * INTO v_to_state
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_to_actor_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','to_combatant_not_found'); END IF;

  IF (v_from_state.actor_type='player' AND v_from_token->>'kind'<>'pc')
     OR (v_from_state.actor_type='npc' AND v_from_token->>'kind'='pc')
     OR (v_to_state.actor_type='player' AND v_to_token->>'kind'<>'pc')
     OR (v_to_state.actor_type='npc' AND v_to_token->>'kind'='pc') THEN
    RETURN jsonb_build_object('status','combatant_token_kind_mismatch','scene_revision',v_scene.revision);
  END IF;

  v_from_size:=gm_s02.scene_grid_footprint_cells_2014(v_from_state.actor_type,v_from_state.sheet_snapshot);
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_to_state.actor_type,v_to_state.sheet_snapshot);
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object('status','actor_size_unknown','scene_revision',v_scene.revision);
  END IF;

  v_from_x:=(v_from_token->>'x')::integer;
  v_from_y:=(v_from_token->>'y')::integer;
  v_to_x:=(v_to_token->>'x')::integer;
  v_to_y:=(v_to_token->>'y')::integer;
  IF v_from_x<0 OR v_from_y<0 OR v_to_x<0 OR v_to_y<0
     OR v_from_x+v_from_size>v_width OR v_from_y+v_from_size>v_height
     OR v_to_x+v_to_size>v_width OR v_to_y+v_to_size>v_height THEN
    RETURN jsonb_build_object('status','combatant_token_out_of_bounds','scene_revision',v_scene.revision);
  END IF;

  v_gap_x:=greatest(
    0,
    v_from_x-(v_to_x+v_to_size-1),
    v_to_x-(v_from_x+v_from_size-1)
  );
  v_gap_y:=greatest(
    0,
    v_from_y-(v_to_y+v_to_size-1),
    v_to_y-(v_from_y+v_from_size-1)
  );
  v_distance_cells:=greatest(v_gap_x,v_gap_y);
  RETURN jsonb_build_object(
    'status','ok','scene_revision',v_scene.revision,
    'distance_cells',v_distance_cells,'distance_feet',v_distance_cells*5,
    'measurement','closest_occupied_square_direct_grid',
    'obstacles_checked',false
  );
END;
$function$;
ALTER FUNCTION gm_s02.scene_grid_distance_internal_2014(uuid,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.scene_grid_distance_internal_2014(uuid,uuid,text,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_request_gm_lay_on_hands_v1(
  p_code text,
  p_invite text,
  p_target_actor_id text,
  p_points_requested integer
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
  v_player public.dnd_players%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_existing gm_s02.lay_on_hands_receipts%ROWTYPE;
  v_resource jsonb;
  v_level integer;
  v_max_points integer;
  v_current_points integer;
  v_healing integer;
  v_target_type text;
  v_receipt_id uuid;
  v_result jsonb;
BEGIN
  IF p_target_actor_id IS NULL OR length(p_target_actor_id) NOT BETWEEN 1 AND 100
     OR p_points_requested IS NULL OR p_points_requested NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;

  -- Serialize receipt preparation with all authoritative V5 combat writes.
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));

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
       NOT IN ('paladin')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_PALADIN_REQUIRED';
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_LEVEL_INVALID';
  END IF;
  v_max_points:=v_level*5;

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_PLAYER_NOT_FOUND';
  END IF;
  v_resource:=v_player.character->'classResources'->'paladin.lay_on_hands';
  IF v_resource IS NULL THEN
    v_current_points:=v_max_points;
    UPDATE public.dnd_players
       SET character=jsonb_set(
         coalesce(character,'{}'::jsonb),
         '{classResources}',
         coalesce(character->'classResources','{}'::jsonb) ||
           jsonb_build_object(
             'paladin.lay_on_hands',
             jsonb_build_object('max',v_max_points,'current',v_max_points,'recharge','long_rest')
           ),
         true
       )
     WHERE id=v_member AND room_id=v_room.id AND role='player';
  ELSE
    IF coalesce(v_resource->>'max','') !~ '^[0-9]+$'
       OR coalesce(v_resource->>'current','') !~ '^[0-9]+$'
       OR (v_resource->>'max')::integer<>v_max_points
       OR (v_resource->>'current')::integer NOT BETWEEN 0 AND v_max_points THEN
      RAISE EXCEPTION 'S02_LAY_ON_HANDS_RESOURCE_INVALID';
    END IF;
    v_current_points:=(v_resource->>'current')::integer;
  END IF;
  IF p_points_requested>v_current_points THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_INSUFFICIENT_POINTS';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;
  IF v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM v_member::text THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_NOT_PLAYERS_TURN';
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter.encounter_id
     AND room_id=v_room.id AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_TURN_ECONOMY_NOT_INITIALIZED'; END IF;

  SELECT * INTO v_existing
    FROM gm_s02.lay_on_hands_receipts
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

  IF v_turn.action_used THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTION_ALREADY_USED';
  END IF;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision
     OR v_actor.hit_points<=0 OR EXISTS (
       SELECT 1
         FROM jsonb_array_elements(
           CASE WHEN jsonb_typeof(v_actor.conditions)='array'
             THEN v_actor.conditions ELSE '[]'::jsonb END
         ) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','stunned','petrified')
     ) THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_ACTOR_CANNOT_ACT';
  END IF;

  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=p_target_actor_id
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_NOT_FOUND'; END IF;
  v_target_type:=lower(coalesce(
    v_target.sheet_snapshot #>> '{statBlock,type}',
    v_target.sheet_snapshot #>> '{statBlock,creatureType}',
    v_target.sheet_snapshot->>'creatureType',
    v_target.sheet_snapshot->>'creature_type',
    ''
  ));
  IF v_target.actor_type='npc' AND
     (v_target_type LIKE '%undead%' OR v_target_type LIKE '%construct%') THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_TYPE_IMMUNE';
  END IF;
  IF v_target.actor_type='npc' AND v_target_type='' THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_TYPE_UNKNOWN';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',
      condition.value->>'conditionId',condition.value #>> '{}'))='dead'
  ) THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_DEAD';
  END IF;
  IF v_target.hit_points>=v_target.maximum_hit_points THEN
    RAISE EXCEPTION 'S02_LAY_ON_HANDS_TARGET_FULL_HP';
  END IF;

  -- The requested amount is only an upper bound. The server spends exactly
  -- the HP actually restored, never points that would exceed missing HP.
  v_healing:=least(p_points_requested,v_current_points,
                   v_target.maximum_hit_points-v_target.hit_points);
  IF v_healing<1 THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_NO_HEALING_NEEDED'; END IF;
  v_receipt_id:=gen_random_uuid();
  v_result:=jsonb_build_object(
    'roll_kind','class_feature',
    'feature_key','lay_on_hands',
    'feature_name','Kutsal Dokunuş',
    'class_level',v_level,
    'points_requested',p_points_requested,
    'points_spent',v_healing,
    'healing_amount',v_healing,
    'encounter_id',v_encounter.encounter_id,
    'encounter_revision',v_encounter.revision,
    'turn_id',v_turn.turn_id,
    'turn_no',v_room.turn_no,
    'sheet_revision',v_binding.revision,
    'source_actor_id',v_member::text,
    'target_actor_id',p_target_actor_id
  );
  INSERT INTO gm_s02.lay_on_hands_receipts(
    id,room_id,member_id,user_id,encounter_id,turn_id,turn_no,
    encounter_revision,sheet_revision,target_actor_id,
    points_requested,points_spent,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_user,v_encounter.encounter_id,
    v_turn.turn_id,v_room.turn_no,v_encounter.revision,v_binding.revision,
    p_target_actor_id,p_points_requested,v_healing,v_result
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (v_room.id,v_room.turn_no,v_member,'roll',
    format('Kutsal Dokunuş · %s Can iyileştirme · Havuzdan %s puan',
      v_healing,v_healing),'party');
  RETURN jsonb_build_object('status','ready','receipt_id',v_receipt_id,'result',v_result);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(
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
  v_receipt gm_s02.lay_on_hands_receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_resource jsonb;
  v_level integer;
  v_max_points integer;
  v_current_points integer;
  v_healing integer;
  v_healed integer;
  v_result jsonb;
  v_target_type text;
  v_conditions jsonb;
  v_target_previous_hp integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_S02_LAY_ON_HANDS_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_user_id IS NULL OR p_member_id IS NULL OR p_command_id IS NULL
     OR p_operation_id IS NULL OR p_request_id IS NULL OR p_receipt_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'V5_S02_LAY_ON_HANDS_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:lay-on-hands:'||p_receipt_id::text,0));

  SELECT * INTO v_receipt
    FROM gm_s02.lay_on_hands_receipts
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.user_id IS DISTINCT FROM p_user_id
     OR v_receipt.encounter_id IS DISTINCT FROM p_encounter_id THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_RECEIPT_NOT_FOUND');
  END IF;
  IF v_receipt.applied_at IS NOT NULL THEN
    IF v_receipt.apply_operation_id IS DISTINCT FROM p_operation_id
       OR v_receipt.apply_result IS NULL THEN
      RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_RECEIPT_ALREADY_APPLIED');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'receipt_id',p_receipt_id,'feature_key','lay_on_hands','feature_outcome','healing',
      'healing_amount',(v_receipt.result->>'healing_amount')::integer,
      'healed_amount',coalesce((v_receipt.apply_result #>> '{receipt,effects,0,healed}')::integer,0),
      'points_spent',v_receipt.points_spent,
      'target_actor_id',v_receipt.target_actor_id,
      'combat_result',v_receipt.apply_result,
      'resulting_revision',v_receipt.apply_result->'resulting_revision'
    );
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND world_id=p_world_id AND campaign_id=p_campaign_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_ENCOUNTER_REVISION_MISMATCH');
  END IF;
  IF v_receipt.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_receipt.turn_no IS DISTINCT FROM (SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id)
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_member_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_TURN_CHANGED');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM p_user_id
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM v_receipt.sheet_revision
     OR lower(coalesce(v_binding.approved_sheet->>'class',''))<>'paladin'
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR (v_binding.approved_sheet->>'level')::integer IS DISTINCT FROM
        (v_receipt.result->>'class_level')::integer
     OR v_receipt.result->>'feature_key'<>'lay_on_hands'
     OR v_receipt.result->>'encounter_id'<>p_encounter_id::text
     OR (v_receipt.result->>'points_spent')::integer IS DISTINCT FROM v_receipt.points_spent
     OR (v_receipt.result->>'healing_amount')::integer IS DISTINCT FROM v_receipt.points_spent THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_CHARACTER_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  v_max_points:=v_level*5;

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=p_member_id AND room_id=p_room_id AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_PLAYER_NOT_FOUND'); END IF;
  v_resource:=v_player.character->'classResources'->'paladin.lay_on_hands';
  IF jsonb_typeof(v_resource) IS DISTINCT FROM 'object'
     OR coalesce(v_resource->>'max','') !~ '^[0-9]+$'
     OR coalesce(v_resource->>'current','') !~ '^[0-9]+$'
     OR (v_resource->>'max')::integer<>v_max_points
     OR (v_resource->>'current')::integer NOT BETWEEN v_receipt.points_spent AND v_max_points THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_RESOURCE_CHANGED');
  END IF;
  v_current_points:=(v_resource->>'current')::integer;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision
     OR v_actor.hit_points<=0 OR EXISTS (
       SELECT 1
         FROM jsonb_array_elements(
           CASE WHEN jsonb_typeof(v_actor.conditions)='array'
             THEN v_actor.conditions ELSE '[]'::jsonb END
         ) condition(value)
        WHERE lower(coalesce(condition.value->>'condition_id',
          condition.value->>'conditionId',condition.value #>> '{}'))
          IN ('incapacitated','unconscious','paralyzed','stunned','petrified')
     ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_ACTOR_CANNOT_ACT');
  END IF;

  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=v_receipt.target_actor_id
   FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points>=v_target.maximum_hit_points THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_INVALID');
  END IF;
  v_target_type:=lower(coalesce(
    v_target.sheet_snapshot #>> '{statBlock,type}',
    v_target.sheet_snapshot #>> '{statBlock,creatureType}',
    v_target.sheet_snapshot->>'creatureType',
    v_target.sheet_snapshot->>'creature_type',''
  ));
  IF v_target.actor_type='npc' AND
     (v_target_type LIKE '%undead%' OR v_target_type LIKE '%construct%' OR v_target_type='') THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_TYPE_INVALID');
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
    ) condition(value)
    WHERE lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',condition.value #>> '{}'))='dead'
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_LAY_ON_HANDS_TARGET_DEAD');
  END IF;
  v_target_previous_hp:=v_target.hit_points;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_turn.turn_id IS DISTINCT FROM v_receipt.turn_id OR v_turn.action_used THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_LAY_ON_HANDS_ACTION_UNAVAILABLE');
  END IF;

  v_healing:=v_receipt.points_spent;
  v_result:=public.gm_v5_apply_combat_effects_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    v_encounter.created_by,p_command_id,p_operation_id,p_request_id,
    p_idempotency_key,p_request_digest,
    jsonb_build_array(jsonb_build_object(
      'type','healing','target_actor_id',v_receipt.target_actor_id,
      'source_actor_id',p_member_id::text,'amount',v_healing
    ))
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN RETURN v_result; END IF;

  -- A creature that regains HP from 0 is no longer unconscious.
  -- Keep the combatant projection and the approved player sheet in sync.
  IF v_target_previous_hp=0
     AND coalesce((v_result #>> '{receipt,effects,0,healed}')::integer,0)>0 THEN
    SELECT coalesce(jsonb_agg(condition.value),'[]'::jsonb)
      INTO v_conditions
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_target.conditions)='array' THEN v_target.conditions ELSE '[]'::jsonb END
      ) condition(value)
     WHERE lower(coalesce(condition.value->>'condition_id',
       condition.value->>'conditionId',condition.value #>> '{}'))<>'unconscious';
    UPDATE gm_combat.combatant_states
       SET conditions=v_conditions,state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id
       AND actor_id=v_receipt.target_actor_id;
    IF v_target.actor_type='player' THEN
      UPDATE public.dnd_players
         SET character=jsonb_set(coalesce(character,'{}'::jsonb),'{conditions}',v_conditions,true)
       WHERE id=v_receipt.target_actor_id::uuid AND room_id=p_room_id AND role='player';
      UPDATE gm_s02.bindings
         SET approved_sheet=jsonb_set(coalesce(approved_sheet,'{}'::jsonb),'{conditions}',v_conditions,true)
       WHERE room_id=p_room_id AND member_id=v_receipt.target_actor_id::uuid;
      UPDATE gm_combat.combatant_states
         SET sheet_snapshot=(SELECT approved_sheet FROM gm_s02.bindings
                              WHERE room_id=p_room_id AND member_id=v_receipt.target_actor_id::uuid)
       WHERE room_id=p_room_id AND encounter_id=p_encounter_id
         AND actor_id=v_receipt.target_actor_id;
    END IF;
  END IF;

  UPDATE gm_combat.turn_economy
     SET action_used=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=p_member_id::text;
  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),
       '{classResources}',
       coalesce(character->'classResources','{}'::jsonb) ||
         jsonb_build_object(
           'paladin.lay_on_hands',
           jsonb_build_object(
             'max',v_max_points,'current',v_current_points-v_receipt.points_spent,
             'recharge','long_rest'
           )
         ),
       true
     )
   WHERE id=p_member_id AND room_id=p_room_id AND role='player';

  v_healed:=coalesce((v_result #>> '{receipt,effects,0,healed}')::integer,0);
  UPDATE gm_s02.lay_on_hands_receipts
     SET applied_at=clock_timestamp(),apply_operation_id=p_operation_id,apply_result=v_result
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status',v_result->>'status',
    'receipt_id',p_receipt_id,'feature_key','lay_on_hands','feature_outcome','healing',
    'healing_amount',v_healing,'healed_amount',v_healed,
    'points_spent',v_receipt.points_spent,'points_remaining',v_current_points-v_receipt.points_spent,
    'target_actor_id',v_receipt.target_actor_id,
    'combat_result',v_result,'resulting_revision',v_result->'resulting_revision'
  );
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_apply_class_feature_rest_v1(
  p_code text,
  p_invite text,
  p_request_id text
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
  v_request_id bigint;
  v_request_data jsonb;
  v_missing integer;
  v_declined integer;
  v_applied boolean;
  v_class text;
  v_level integer;
  v_player public.dnd_players%ROWTYPE;
BEGIN
  IF p_request_id IS NULL OR length(p_request_id) NOT BETWEEN 1 AND 120 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_INVALID';
  END IF;
  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_APPROVED_SHEET_REQUIRED';
  END IF;
  v_class:=lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'));
  IF v_class NOT IN ('fighter','savasci','paladin')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','ignored');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_LEVEL_INVALID';
  END IF;

  -- The request itself is found separately because the stream contains vote and
  -- applied events. Bind it to the authenticated requester's player message.
  SELECT m.id,
         substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb
    INTO v_request_id,v_request_data
    FROM public.dnd_messages m
   WHERE m.room_id=v_room.id AND m.kind='action'
     AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
     AND right(m.content,2)=']]'
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'action'='request'
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'id'=p_request_id
     AND (substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb)->>'requesterId'=m.player_id::text
   ORDER BY m.id DESC LIMIT 1;
  IF v_request_id IS NULL THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_NOT_FOUND'; END IF;
  IF v_request_data->>'kind' NOT IN ('short','long') THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_KIND_INVALID';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.dnd_messages m
     WHERE m.room_id=v_room.id AND m.kind='action' AND right(m.content,2)=']]'
       AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='cancel'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
       AND m.player_id::text=v_request_data->>'requesterId'
  ) THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_REQUEST_CANCELLED'; END IF;

  SELECT count(*)::integer INTO v_missing
    FROM public.dnd_players p
   WHERE p.room_id=v_room.id AND p.role='player'
     AND p.id::text<>v_request_data->>'requesterId'
     AND NOT EXISTS (
       SELECT 1 FROM public.dnd_messages m
        WHERE m.room_id=v_room.id AND m.kind='action' AND m.player_id=p.id
          AND right(m.content,2)=']]'
          AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='approve'
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId'=p.id::text
     );
  SELECT count(*)::integer INTO v_declined
    FROM public.dnd_messages m
   WHERE m.room_id=v_room.id AND m.kind='action' AND right(m.content,2)=']]'
     AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
     AND m.player_id::text=(substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId')
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='decline'
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
       FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id;
  IF v_missing>0 OR v_declined>0 THEN
    RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_NOT_UNANIMOUS';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.dnd_messages m
     WHERE m.room_id=v_room.id AND m.kind='action' AND m.player_id=v_member
       AND right(m.content,2)=']]'
       AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='applied'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_request_id
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId'=v_member::text
  ) INTO v_applied;
  IF NOT v_applied THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_PLAYER_NOT_APPLIED'; END IF;

  IF EXISTS (
    SELECT 1 FROM gm_combat.encounters
     WHERE room_id=v_room.id AND status IN ('collecting_initiative','active','paused')
  ) THEN RAISE EXCEPTION 'S02_CLASS_FEATURE_REST_COMBAT_ACTIVE'; END IF;

  IF v_class='paladin' THEN
    IF v_request_data->>'kind'<>'long' THEN
      RETURN jsonb_build_object(
        'status','ignored','feature_key','lay_on_hands',
        'reset_kind','long_rest','rest_request_id',p_request_id
      );
    END IF;

    SELECT * INTO v_player
      FROM public.dnd_players
     WHERE id=v_member AND room_id=v_room.id AND role='player'
     FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'S02_LAY_ON_HANDS_PLAYER_NOT_FOUND'; END IF;

    UPDATE public.dnd_players AS player
       SET character=jsonb_set(
         coalesce(player.character,'{}'::jsonb),
         '{classResources}',
         coalesce(player.character->'classResources','{}'::jsonb) ||
           jsonb_build_object(
             'paladin.lay_on_hands',
             jsonb_build_object('max',v_level*5,'current',v_level*5,'recharge','long_rest')
           ),
         true
       )
     WHERE player.id=v_member AND player.room_id=v_room.id AND player.role='player';

    RETURN jsonb_build_object(
      'status','committed','feature_key','lay_on_hands',
      'points_max',v_level*5,'points_remaining',v_level*5,
      'reset_kind','long_rest','rest_request_id',p_request_id
    );
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,
    source_revision,last_rest_request_id
  ) VALUES (
    v_room.id,v_member,'second_wind',1,1,'short_or_long_rest',
    v_binding.revision,p_request_id
  )
  ON CONFLICT (room_id,member_id,feature_key) DO UPDATE
    SET maximum_uses=1,uses_remaining=1,reset_kind='short_or_long_rest',
        source_revision=EXCLUDED.source_revision,
        last_rest_request_id=EXCLUDED.last_rest_request_id,
        updated_at=clock_timestamp()
  WHERE gm_s02.class_feature_resources.last_rest_request_id
        IS DISTINCT FROM EXCLUDED.last_rest_request_id;

  UPDATE public.dnd_players AS player
     SET character = jsonb_set(
       coalesce(player.character, '{}'::jsonb),
       '{classResources}',
       coalesce(player.character->'classResources', '{}'::jsonb) ||
         jsonb_build_object(
           'fighter.second_wind',
           coalesce(player.character->'classResources'->'fighter.second_wind', '{}'::jsonb) ||
             jsonb_build_object('max',1,'current',1,'recharge','short_or_long_rest')
         ),
       true
     )
   WHERE player.id=v_member
     AND player.room_id=v_room.id
     AND player.role='player';

  RETURN jsonb_build_object('status','committed','feature_key','second_wind',
    'uses_remaining',1,'reset_kind','short_or_long_rest','rest_request_id',p_request_id);
END;
$fn$;

ALTER FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) OWNER TO postgres;
ALTER FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_request_gm_lay_on_hands_v1(text,text,text,integer) TO authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_apply_s02_lay_on_hands_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
