-- D&D 5e 2014 Fighter Second Wind: S-02 roll + atomic Combat Owner application.
-- Player HP is never accepted from the browser. Resource use and bonus-action cost
-- commit in the same transaction as the authoritative healing effect.
BEGIN;

CREATE TABLE gm_s02.class_feature_resources (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  feature_key text NOT NULL CHECK (feature_key='second_wind'),
  maximum_uses integer NOT NULL CHECK (maximum_uses=1),
  uses_remaining integer NOT NULL CHECK (uses_remaining BETWEEN 0 AND maximum_uses),
  reset_kind text NOT NULL CHECK (reset_kind='short_or_long_rest'),
  source_revision bigint NOT NULL CHECK (source_revision>=0),
  last_rest_request_id text,
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (room_id,member_id,feature_key)
);
ALTER TABLE gm_s02.class_feature_resources OWNER TO postgres;
ALTER TABLE gm_s02.class_feature_resources ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.class_feature_resources FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE gm_s02.second_wind_receipts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  user_id uuid NOT NULL,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  turn_id uuid NOT NULL,
  turn_no integer NOT NULL,
  encounter_revision bigint NOT NULL CHECK (encounter_revision>=1),
  sheet_revision bigint NOT NULL CHECK (sheet_revision>=0),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  applied_at timestamptz,
  apply_operation_id uuid,
  apply_result jsonb,
  CONSTRAINT gm_s02_second_wind_one_receipt_per_turn_uq
    UNIQUE (room_id,member_id,encounter_id,turn_id)
);
ALTER TABLE gm_s02.second_wind_receipts OWNER TO postgres;
ALTER TABLE gm_s02.second_wind_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.second_wind_receipts FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_roll_gm_second_wind_v1(
  p_code text,
  p_invite text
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
  v_existing gm_s02.second_wind_receipts%ROWTYPE;
  v_sheet jsonb;
  v_level integer;
  v_roll integer;
  v_healing integer;
  v_receipt_id uuid;
  v_result jsonb;
  v_log text;
BEGIN
  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code))
     AND invite_key=trim(p_invite)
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
  v_sheet:=v_binding.approved_sheet;
  IF lower(translate(coalesce(v_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('fighter','savasci')
     OR coalesce(v_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_SECOND_WIND_FIGHTER_REQUIRED';
  END IF;
  v_level:=(v_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_SECOND_WIND_LEVEL_INVALID';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SECOND_WIND_ACTIVE_V5_ENCOUNTER_REQUIRED'; END IF;
  IF v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM v_member::text THEN
    RAISE EXCEPTION 'S02_SECOND_WIND_NOT_PLAYERS_TURN';
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=v_encounter.encounter_id
     AND room_id=v_room.id AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_SECOND_WIND_TURN_ECONOMY_NOT_INITIALIZED'; END IF;

  -- A receipt already created for this turn is returned unchanged. This makes
  -- a lost browser response/retry incapable of generating a second d10.
  SELECT * INTO v_existing
    FROM gm_s02.second_wind_receipts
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
    RAISE EXCEPTION 'S02_SECOND_WIND_BONUS_ACTION_ALREADY_USED';
  END IF;
  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION 'S02_SECOND_WIND_CHARACTER_REVISION_CHANGED';
  END IF;
  IF v_actor.hit_points<=0 OR EXISTS (
    SELECT 1
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_actor.conditions)='array'
          THEN v_actor.conditions ELSE '[]'::jsonb END
      ) condition(value)
     WHERE lower(coalesce(
       condition.value->>'condition_id',
       condition.value->>'conditionId',
       condition.value #>> '{}'
     )) IN ('incapacitated','unconscious','paralyzed','stunned','petrified')
  ) THEN
    RAISE EXCEPTION 'S02_SECOND_WIND_ACTOR_CANNOT_ACT';
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,
    reset_kind,source_revision
  ) VALUES (
    v_room.id,v_member,'second_wind',1,1,'short_or_long_rest',v_binding.revision
  )
  ON CONFLICT (room_id,member_id,feature_key) DO UPDATE
    SET source_revision=EXCLUDED.source_revision,
        updated_at=clock_timestamp();

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='second_wind'
   FOR UPDATE;
  UPDATE public.dnd_players AS player
     SET character = jsonb_set(
       coalesce(player.character, '{}'::jsonb),
       '{classResources}',
       coalesce(player.character->'classResources', '{}'::jsonb) ||
         jsonb_build_object(
           'fighter.second_wind',
           coalesce(player.character->'classResources'->'fighter.second_wind', '{}'::jsonb) ||
             jsonb_build_object('max',1,'current',coalesce(v_resource.uses_remaining,0),'recharge','short_or_long_rest')
         ),
       true
     )
   WHERE player.id=v_member
     AND player.room_id=v_room.id
     AND player.role='player';

  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_SECOND_WIND_NO_USES_REMAINING';
  END IF;

  v_roll:=1+floor(random()*10)::integer;
  v_healing:=v_roll+v_level;
  v_receipt_id:=gen_random_uuid();
  v_result:=jsonb_build_object(
    'roll_kind','class_feature',
    'feature_key','second_wind',
    'feature_name','İkinci Rüzgâr',
    'die','d10',
    'roll',v_roll,
    'class_level',v_level,
    'healing_amount',v_healing,
    'encounter_id',v_encounter.encounter_id,
    'encounter_revision',v_encounter.revision,
    'turn_id',v_turn.turn_id,
    'turn_no',v_room.turn_no,
    'sheet_revision',v_binding.revision,
    'target_actor_id',v_member::text
  );

  INSERT INTO gm_s02.second_wind_receipts(
    id,room_id,member_id,user_id,encounter_id,turn_id,turn_no,
    encounter_revision,sheet_revision,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_user,v_encounter.encounter_id,
    v_turn.turn_id,v_room.turn_no,v_encounter.revision,v_binding.revision,v_result
  );

  v_log:=format('İkinci Rüzgâr · D10 [%s] + Savaşçı seviyesi %s = %s Can iyileştirme',v_roll,v_level,v_healing);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','ready','receipt_id',v_receipt_id,'result',v_result);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.gm_v5_apply_s02_second_wind_receipt_v1(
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
  v_receipt gm_s02.second_wind_receipts%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_actor gm_combat.combatant_states%ROWTYPE;
  v_result jsonb;
  v_healing integer;
  v_healed integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_S02_SECOND_WIND_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_user_id IS NULL OR p_member_id IS NULL OR p_command_id IS NULL
     OR p_operation_id IS NULL OR p_request_id IS NULL OR p_receipt_id IS NULL
     OR p_idempotency_key IS NULL OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'V5_S02_SECOND_WIND_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:second-wind:'||p_receipt_id::text,0));

  SELECT * INTO v_receipt
    FROM gm_s02.second_wind_receipts
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.user_id IS DISTINCT FROM p_user_id
     OR v_receipt.encounter_id IS DISTINCT FROM p_encounter_id THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_SECOND_WIND_RECEIPT_NOT_FOUND');
  END IF;

  IF v_receipt.applied_at IS NOT NULL THEN
    IF v_receipt.apply_operation_id IS DISTINCT FROM p_operation_id
       OR v_receipt.apply_result IS NULL THEN
      RETURN jsonb_build_object('status','conflict','error_code','V5_S02_SECOND_WIND_RECEIPT_ALREADY_APPLIED');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'receipt_id',p_receipt_id,'original_operation_id',v_receipt.apply_operation_id,
      'feature_key','second_wind','feature_outcome','healing',
      'healing_amount',(v_receipt.result->>'healing_amount')::integer,
      'healed_amount',coalesce((v_receipt.apply_result #>> '{receipt,effects,0,healed}')::integer,0),
      'feature_result',v_receipt.result,'combat_result',v_receipt.apply_result,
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
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_SECOND_WIND_ENCOUNTER_REVISION_MISMATCH');
  END IF;
  IF v_receipt.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_receipt.turn_no IS DISTINCT FROM (SELECT turn_no FROM public.dnd_rooms WHERE id=p_room_id)
     OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM p_member_id::text THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_SECOND_WIND_TURN_CHANGED');
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM p_user_id
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_binding.revision IS DISTINCT FROM v_receipt.sheet_revision THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_SECOND_WIND_PLAYER_BINDING_INVALID');
  END IF;
  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('fighter','savasci')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR (v_binding.approved_sheet->>'level')::integer IS DISTINCT FROM
        (v_receipt.result->>'class_level')::integer
     OR v_binding.approved_sheet->>'class' IS NULL
     OR v_receipt.result->>'roll_kind'<>'class_feature'
     OR v_receipt.result->>'feature_key'<>'second_wind'
     OR v_receipt.result->>'encounter_id'<>p_encounter_id::text
     OR coalesce(v_receipt.result->>'roll','') !~ '^(?:[1-9]|10)$'
     OR coalesce(v_receipt.result->>'healing_amount','') !~ '^[0-9]{1,2}$'
     OR (v_receipt.result->>'healing_amount')::integer <>
        (v_receipt.result->>'roll')::integer+(v_receipt.result->>'class_level')::integer THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_SECOND_WIND_RESULT_INVALID');
  END IF;

  SELECT * INTO v_actor
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_actor.actor_type<>'player'
     OR v_actor.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_SECOND_WIND_CHARACTER_REVISION_CHANGED');
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=p_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_turn.turn_id IS DISTINCT FROM v_receipt.turn_id
     OR v_turn.actor_id IS DISTINCT FROM p_member_id::text
     OR v_turn.bonus_action_used THEN
    RETURN jsonb_build_object('status','conflict','error_code','V5_S02_SECOND_WIND_BONUS_ACTION_UNAVAILABLE');
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=p_room_id AND member_id=p_member_id
     AND feature_key='second_wind'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1
     OR v_resource.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','rejected','error_code','V5_S02_SECOND_WIND_NO_USES_REMAINING');
  END IF;

  v_healing:=(v_receipt.result->>'healing_amount')::integer;
  v_result:=public.gm_v5_apply_combat_effects_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,p_expected_revision,
    v_encounter.created_by,p_command_id,p_operation_id,p_request_id,
    p_idempotency_key,p_request_digest,
    jsonb_build_array(jsonb_build_object(
      'type','healing','target_actor_id',p_member_id::text,
      'source_actor_id',p_member_id::text,'amount',v_healing
    ))
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RETURN v_result;
  END IF;

  UPDATE gm_combat.turn_economy
     SET bonus_action_used=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=p_member_id::text;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=0,updated_at=clock_timestamp()
   WHERE room_id=p_room_id AND member_id=p_member_id AND feature_key='second_wind';
  UPDATE public.dnd_players AS player
     SET character = jsonb_set(
       coalesce(player.character, '{}'::jsonb),
       '{classResources}',
       coalesce(player.character->'classResources', '{}'::jsonb) ||
         jsonb_build_object(
           'fighter.second_wind',
           coalesce(player.character->'classResources'->'fighter.second_wind', '{}'::jsonb) ||
             jsonb_build_object('max',1,'current',0,'recharge','short_or_long_rest')
         ),
       true
     )
   WHERE player.id=p_member_id
     AND player.room_id=p_room_id
     AND player.role='player';

  v_healed:=coalesce((v_result #>> '{receipt,effects,0,healed}')::integer,0);

  UPDATE gm_s02.second_wind_receipts
     SET applied_at=clock_timestamp(),
         apply_operation_id=p_operation_id,
         apply_result=v_result
   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status',v_result->>'status',
    'receipt_id',p_receipt_id,'feature_key','second_wind','feature_outcome','healing',
    'healing_amount',v_healing,'healed_amount',v_healed,
    'feature_result',v_receipt.result,'combat_result',v_result,
    'resulting_revision',v_result->'resulting_revision'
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
  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('fighter','savasci')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','ignored','feature_key','second_wind');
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

ALTER FUNCTION public.s02_roll_gm_second_wind_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_apply_s02_second_wind_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) OWNER TO postgres;
ALTER FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.s02_roll_gm_second_wind_v1(text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_second_wind_v1(text,text) TO authenticated;
REVOKE ALL ON FUNCTION public.gm_v5_apply_s02_second_wind_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_apply_s02_second_wind_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid) TO service_role;
REVOKE ALL ON FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
