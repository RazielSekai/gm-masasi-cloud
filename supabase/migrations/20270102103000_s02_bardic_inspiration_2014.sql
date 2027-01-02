-- D&D 5e 2014 Bard: Bardic Inspiration (grant + ability-check/saving-throw spend).
-- Combat-only grant V1: same-room player recipient, visible grid token, <=60 ft.
-- The die is a durable S-02 effect and is added before the GM acknowledges the roll.
BEGIN;

ALTER TABLE gm_s02.class_feature_resources
  DROP CONSTRAINT IF EXISTS class_feature_resources_feature_key_check;
ALTER TABLE gm_s02.class_feature_resources
  ADD CONSTRAINT class_feature_resources_feature_key_check
  CHECK (feature_key IN ('second_wind','barbarian_rage','monk_ki','bardic_inspiration'));

CREATE OR REPLACE FUNCTION gm_s02.bardic_inspiration_uses_2014(p_charisma integer)
RETURNS integer
LANGUAGE sql IMMUTABLE SECURITY DEFINER SET search_path=pg_catalog
AS $fn$
  SELECT greatest(1,least(20,floor((p_charisma-10)::numeric/2)::integer));
$fn$;

CREATE OR REPLACE FUNCTION gm_s02.bardic_inspiration_die_faces_2014(p_level integer)
RETURNS integer
LANGUAGE sql IMMUTABLE SECURITY DEFINER SET search_path=pg_catalog
AS $fn$
  SELECT CASE WHEN p_level>=15 THEN 12
              WHEN p_level>=10 THEN 10
              WHEN p_level>=5 THEN 8
              ELSE 6 END;
$fn$;

REVOKE ALL ON FUNCTION gm_s02.bardic_inspiration_uses_2014(integer),
  gm_s02.bardic_inspiration_die_faces_2014(integer)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE gm_s02.bardic_inspiration_effects_2014 (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE CASCADE,
  source_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  target_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  die_faces integer NOT NULL CHECK (die_faces IN (6,8,10,12)),
  status text NOT NULL DEFAULT 'active'
    CHECK (status IN ('active','consumed','expired','revoked')),
  granted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  expires_at timestamptz NOT NULL,
  used_at timestamptz,
  used_by_receipt_id uuid,
  source_sheet_revision bigint NOT NULL CHECK (source_sheet_revision>=0),
  grant_receipt_id uuid NOT NULL,
  CHECK (source_member_id<>target_member_id),
  CHECK (expires_at>granted_at),
  CHECK ((status='consumed')=(used_at IS NOT NULL))
);
ALTER TABLE gm_s02.bardic_inspiration_effects_2014 OWNER TO postgres;
ALTER TABLE gm_s02.bardic_inspiration_effects_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.bardic_inspiration_effects_2014
  FROM PUBLIC,anon,authenticated,service_role;
CREATE UNIQUE INDEX bardic_inspiration_one_active_die_per_target_2014
  ON gm_s02.bardic_inspiration_effects_2014(room_id,target_member_id)
  WHERE status='active';

CREATE TABLE gm_s02.bardic_inspiration_grant_receipts_2014 (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  target_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE CASCADE,
  turn_id uuid NOT NULL,
  request_id uuid NOT NULL,
  sheet_revision bigint NOT NULL CHECK (sheet_revision>=0),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,member_id,request_id),
  UNIQUE(room_id,member_id,encounter_id,turn_id)
);
ALTER TABLE gm_s02.bardic_inspiration_grant_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.bardic_inspiration_grant_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.bardic_inspiration_grant_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE gm_s02.bardic_inspiration_spend_receipts_2014 (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  inspiration_effect_id uuid NOT NULL
    REFERENCES gm_s02.bardic_inspiration_effects_2014(id) ON DELETE RESTRICT,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(room_id,member_id,request_id),
  UNIQUE(room_id,member_id,roll_receipt_id)
);
ALTER TABLE gm_s02.bardic_inspiration_spend_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.bardic_inspiration_spend_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.bardic_inspiration_spend_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_bardic_inspiration_grant_v1(
  p_code text,
  p_invite text,
  p_target_member_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_user uuid;
  v_member uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_target_player public.dnd_players%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_source_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_source_token jsonb;
  v_target_token jsonb;
  v_source_count integer;
  v_target_count integer;
  v_source_size integer;
  v_target_size integer;
  v_source_x integer;
  v_source_y integer;
  v_target_x integer;
  v_target_y integer;
  v_width integer;
  v_height integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_cells integer;
  v_level integer;
  v_charisma integer;
  v_max_uses integer;
  v_uses_remaining integer;
  v_die_faces integer;
  v_reset_kind text;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_existing gm_s02.bardic_inspiration_grant_receipts_2014%ROWTYPE;
  v_receipt_id uuid;
  v_effect_id uuid;
  v_expires_at timestamptz;
  v_target_name text;
  v_result jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_request_id IS NULL OR p_target_member_id IS NULL THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;

  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);
  IF v_member=p_target_member_id THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_CANNOT_TARGET_SELF';
  END IF;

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
       NOT IN ('bard','ozan')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$'
     OR coalesce(v_binding.approved_sheet #>> '{abilityScores,cha}','') !~ '^[3-9]$|^1[0-9]$|^20$' THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_BARD_SHEET_REQUIRED';
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  v_charisma:=(v_binding.approved_sheet #>> '{abilityScores,cha}')::integer;
  IF v_level NOT BETWEEN 1 AND 20 OR v_charisma NOT BETWEEN 3 AND 20 THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_SHEET_VALUE_INVALID';
  END IF;
  v_max_uses:=gm_s02.bardic_inspiration_uses_2014(v_charisma);
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_level);
  v_reset_kind:=CASE WHEN v_level>=5 THEN 'short_or_long_rest' ELSE 'long_rest' END;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id
   LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_ACTIVE_ENCOUNTER_REQUIRED'; END IF;
  IF v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM v_member::text THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_NOT_PLAYERS_TURN';
  END IF;

  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_TURN_ECONOMY_NOT_INITIALIZED'; END IF;

  SELECT * INTO v_existing
    FROM gm_s02.bardic_inspiration_grant_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member
     AND encounter_id=v_encounter.encounter_id AND turn_id=v_turn.turn_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN jsonb_build_object('status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result,'idempotent_replay',true);
  END IF;
  IF v_turn.bonus_action_used THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_BONUS_ACTION_ALREADY_USED';
  END IF;

  SELECT * INTO v_source_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR v_source_state.actor_type<>'player'
     OR v_source_state.source_revision IS DISTINCT FROM v_binding.revision
     OR v_source_state.hit_points<=0
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(
         CASE WHEN jsonb_typeof(v_source_state.conditions)='array'
           THEN v_source_state.conditions ELSE '[]'::jsonb END
       ) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','stunned','petrified')
     ) THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_SOURCE_CANNOT_ACT';
  END IF;

  SELECT * INTO v_target_player
    FROM public.dnd_players
   WHERE id=p_target_member_id AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_TARGET_NOT_IN_ROOM'; END IF;

  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=p_target_member_id::text
   FOR UPDATE;
  IF NOT FOUND OR v_target_state.actor_type<>'player'
     OR v_target_state.hit_points<=0
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(
         CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
           THEN v_target_state.conditions ELSE '[]'::jsonb END
       ) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('deafened','unconscious')
     ) THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_TARGET_CANNOT_HEAR';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array'
     OR coalesce(v_scene.scene_json->>'width','') !~ '^[0-9]+$'
     OR coalesce(v_scene.scene_json->>'height','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_SCENE_GRID_REQUIRED';
  END IF;
  v_width:=(v_scene.scene_json->>'width')::integer;
  v_height:=(v_scene.scene_json->>'height')::integer;

  SELECT count(*) INTO v_source_count
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT count(*) INTO v_target_count
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_target_member_id::text;
  IF v_source_count<>1 OR v_target_count<>1 THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_ACTOR_TOKEN_REQUIRED';
  END IF;

  SELECT e.value INTO v_source_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_target_member_id::text;
  IF v_source_token->>'kind'<>'pc' OR v_target_token->>'kind'<>'pc'
     OR coalesce(v_source_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_source_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_TOKEN_GEOMETRY_INVALID';
  END IF;

  v_source_size:=gm_s02.scene_grid_footprint_cells_2014(
    v_source_state.actor_type,v_source_state.sheet_snapshot
  );
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
    v_target_state.actor_type,v_target_state.sheet_snapshot
  );
  IF v_source_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_source_x:=(v_source_token->>'x')::integer;
  v_source_y:=(v_source_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  IF v_source_x<0 OR v_source_y<0 OR v_target_x<0 OR v_target_y<0
     OR v_source_x+v_source_size>v_width OR v_source_y+v_source_size>v_height
     OR v_target_x+v_target_size>v_width OR v_target_y+v_target_size>v_height THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_TOKEN_OUT_OF_BOUNDS';
  END IF;
  v_gap_x:=greatest(0,v_source_x-(v_target_x+v_target_size-1),
    v_target_x-(v_source_x+v_source_size-1));
  v_gap_y:=greatest(0,v_source_y-(v_target_y+v_target_size-1),
    v_target_y-(v_source_y+v_source_size-1));
  v_distance_cells:=greatest(v_gap_x,v_gap_y);
  IF v_distance_cells>12 THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_TARGET_OUT_OF_RANGE';
  END IF;

  UPDATE gm_s02.bardic_inspiration_effects_2014
     SET status='expired'
   WHERE room_id=v_room.id AND target_member_id=p_target_member_id
     AND status='active' AND expires_at<=clock_timestamp();
  IF EXISTS (
    SELECT 1 FROM gm_s02.bardic_inspiration_effects_2014
     WHERE room_id=v_room.id AND target_member_id=p_target_member_id
       AND status='active' AND expires_at>clock_timestamp()
  ) THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_TARGET_ALREADY_INSPIRED';
  END IF;

  INSERT INTO gm_s02.class_feature_resources(
    room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
  ) VALUES (
    v_room.id,v_member,'bardic_inspiration',v_max_uses,v_max_uses,v_reset_kind,v_binding.revision
  )
  ON CONFLICT (room_id,member_id,feature_key) DO UPDATE
    SET maximum_uses=EXCLUDED.maximum_uses,
        uses_remaining=least(gm_s02.class_feature_resources.uses_remaining,EXCLUDED.maximum_uses),
        reset_kind=EXCLUDED.reset_kind,
        source_revision=EXCLUDED.source_revision,
        updated_at=clock_timestamp();

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_max_uses
     OR v_resource.reset_kind IS DISTINCT FROM v_reset_kind
     OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_NO_USES_OR_RESOURCE_INVALID';
  END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
  RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_NO_USES_REMAINING'; END IF;

  UPDATE gm_combat.turn_economy
     SET bonus_action_used=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND turn_id=v_turn.turn_id
     AND bonus_action_used=false;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_BONUS_ACTION_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb) ||
         jsonb_build_object('bard.bardic_inspiration',
           jsonb_build_object('max',v_max_uses,'current',v_uses_remaining,'recharge',v_reset_kind)),
       true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';

  v_receipt_id:=gen_random_uuid();
  v_effect_id:=gen_random_uuid();
  v_expires_at:=clock_timestamp()+interval '10 minutes';
  v_target_name:=coalesce(nullif(v_target_player.display_name,''),'Müttefik');
  v_result:=jsonb_build_object(
    'roll_kind','class_feature','feature_key','bardic_inspiration',
    'feature_name','Ozan Esini','target_member_id',p_target_member_id,
    'target_name',v_target_name,'die_faces',v_die_faces,'die','d'||v_die_faces,
    'uses_maximum',v_max_uses,'uses_remaining',v_uses_remaining,
    'range_feet',v_distance_cells*5,'maximum_range_feet',60,
    'expires_at',v_expires_at,'effect_id',v_effect_id,
    'encounter_id',v_encounter.encounter_id,'turn_id',v_turn.turn_id,
    'sheet_revision',v_binding.revision
  );

  INSERT INTO gm_s02.bardic_inspiration_grant_receipts_2014(
    id,room_id,member_id,target_member_id,encounter_id,turn_id,request_id,
    sheet_revision,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,p_target_member_id,v_encounter.encounter_id,
    v_turn.turn_id,p_request_id,v_binding.revision,v_result
  );

  INSERT INTO gm_s02.bardic_inspiration_effects_2014(
    id,room_id,encounter_id,source_member_id,target_member_id,die_faces,
    status,expires_at,source_sheet_revision,grant_receipt_id
  ) VALUES (
    v_effect_id,v_room.id,v_encounter.encounter_id,v_member,p_target_member_id,
    v_die_faces,'active',v_expires_at,v_binding.revision,v_receipt_id
  );

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('status','active','die_faces',v_die_faces,
         'source_member_id',v_member,'expires_at',v_expires_at,'effect_id',v_effect_id),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=p_target_member_id::text;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (
    v_room.id,v_room.turn_no,v_member,'roll',
    format('Ozan Esini · %s, d%s Esin zarı kazandı · 10 dakika · %s/60 fit · %s kullanım kaldı',
      v_target_name,v_die_faces,v_distance_cells*5,v_uses_remaining),
    'party'
  );

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,'result',v_result);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_bardic_inspiration_spend_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_effect gm_s02.bardic_inspiration_effects_2014%ROWTYPE;
  v_existing gm_s02.bardic_inspiration_spend_receipts_2014%ROWTYPE;
  v_result jsonb;
  v_output jsonb;
  v_bonus integer;
  v_total integer;
  v_dc integer;
  v_success boolean;
  v_log text;
  v_spend_id uuid;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_AUTH_OR_INPUT_INVALID';
  END IF;
  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.bardic_inspiration_spend_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN jsonb_build_object('status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result,'idempotent_replay',true);
  END IF;

  SELECT * INTO v_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND member_id=v_member
     AND request_kind='check'
     AND rpc_result->>'receipt_id'=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND OR jsonb_typeof(v_request.rpc_result->'result') IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_CHECK_RECEIPT_REQUIRED';
  END IF;
  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_member AND permit_id=v_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_CHECK_NOT_CONSUMED';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM public.dnd_rooms room
      CROSS JOIN LATERAL jsonb_array_elements(
        CASE WHEN jsonb_typeof(room.gm_memory->'decisions')='array'
          THEN room.gm_memory->'decisions' ELSE '[]'::jsonb END
      ) decision(value)
     WHERE room.id=v_room.id
       AND decision.value->>'kind'='s02_roll_resolution'
       AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_GM_ALREADY_RESOLVED_ROLL';
  END IF;

  v_result:=v_request.rpc_result->'result';
  IF coalesce(v_result->>'ability','') NOT IN ('str','dex','con','int','wis','cha')
     OR coalesce(v_result->>'dc','') !~ '^[0-9]{1,2}$'
     OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}$' THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_CHECK_RESULT_INVALID';
  END IF;
  IF v_result ? 'bardic_inspiration_bonus' THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_NO_ACTIVE_DIE';
  END IF;
  v_dc:=(v_result->>'dc')::integer;
  v_total:=(v_result->>'total')::integer;

  SELECT * INTO v_effect
    FROM gm_s02.bardic_inspiration_effects_2014
   WHERE room_id=v_room.id AND target_member_id=v_member
     AND status='active' AND expires_at>clock_timestamp()
   ORDER BY granted_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_NO_ACTIVE_DIE'; END IF;

  v_bonus:=1+floor(random()*v_effect.die_faces)::integer;
  v_total:=v_total+v_bonus;
  v_success:=v_total>=v_dc;
  v_log:=format('Ozan Esini eklendi · d%s [%s] · Yeni toplam %s / ZN %s · %s',
    v_effect.die_faces,v_bonus,v_total,v_dc,
    CASE WHEN v_success THEN 'BAŞARILI' ELSE 'BAŞARISIZ' END);
  v_result:=v_result||jsonb_build_object(
    'total',v_total,'success',v_success,
    'bardic_inspiration_bonus',v_bonus,
    'bardic_inspiration_die_faces',v_effect.die_faces,
    'bardic_inspiration_effect_id',v_effect.id,
    'roll_message',coalesce(v_result->>'roll_message','')||' · '||v_log
  );
  v_output:=v_request.rpc_result||jsonb_build_object('result',v_result);

  UPDATE gm_s02.roll_requests SET rpc_result=v_output
   WHERE room_id=v_room.id AND member_id=v_member
     AND permit_id=v_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=result||jsonb_build_object(
       'total',v_total,'bardic_inspiration_bonus',v_bonus,
       'bardic_inspiration_die_faces',v_effect.die_faces,
       'bardic_inspiration_effect_id',v_effect.id
     )
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_member;

  UPDATE gm_s02.bardic_inspiration_effects_2014
     SET status='consumed',used_at=clock_timestamp(),used_by_receipt_id=p_roll_receipt_id
   WHERE id=v_effect.id AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_EFFECT_SPEND_RACE'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('status','consumed','die_faces',v_effect.die_faces,
         'used_receipt_id',p_roll_receipt_id),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND actor_id=v_member::text
     AND encounter_id=v_effect.encounter_id;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  v_spend_id:=gen_random_uuid();
  INSERT INTO gm_s02.bardic_inspiration_spend_receipts_2014(
    id,room_id,member_id,request_id,inspiration_effect_id,roll_receipt_id,result
  ) VALUES (
    v_spend_id,v_room.id,v_member,p_request_id,v_effect.id,p_roll_receipt_id,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'inspiration_effect_id',v_effect.id,'die_faces',v_effect.die_faces,
      'bonus',v_bonus,'total',v_total,'dc',v_dc,'success',v_success)
  );

  RETURN jsonb_build_object('status','committed','receipt_id',v_spend_id,
    'result',jsonb_build_object('bonus',v_bonus,'die_faces',v_effect.die_faces,
      'total',v_total,'dc',v_dc,'success',v_success,
      'roll_receipt_id',p_roll_receipt_id));
END;
$fn$;


-- Extend the existing unanimous short/long-rest handler without replacing its
-- shared Fighter/Monk paths. This remains compatible with later class branches.
DO $patch_bardic_inspiration_rest$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_anchor text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_apply_class_feature_rest_v1(text,text,text)'::regprocedure),
    E'\r',''
  );

  -- Preserve any earlier class allow-list entries added by Fighter, Paladin,
  -- Barbarian or Monk migrations, then add Bard's canonical IDs.
  v_old:=substring(
    v_definition FROM 'NOT IN[[:space:]]*[(][^)]*fighter[^)]*savasci[^)]*[)]'
  );
  IF v_old IS NULL THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_REST_CLASS_GUARD_ANCHOR_MISSING';
  END IF;
  IF position('bard' IN v_old)=0 AND position('ozan' IN v_old)=0 THEN
    v_new:=regexp_replace(v_old,'\)$',',''bard'',''ozan'')');
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  -- The modern Hit-Dice handler already resets classResources JSON according
  -- to each resource's recharge cadence. This branch synchronizes the private
  -- server resource row and leaves the committed HP/Hit Dice proof intact.
  v_new:=$bard_branch$
  IF v_class IN ('bard','ozan') THEN
    DECLARE
      v_bard_level integer;
      v_bard_charisma integer;
      v_bard_max_uses integer;
      v_bard_reset_kind text;
      v_bard_remaining integer;
      v_bard_refresh boolean;
    BEGIN
      IF coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$'
         OR coalesce(v_binding.approved_sheet #>> '{abilityScores,cha}','') !~ '^[3-9]$|^1[0-9]$|^20$' THEN
        RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_REST_SHEET_INVALID';
      END IF;
      v_bard_level:=(v_binding.approved_sheet->>'level')::integer;
      v_bard_charisma:=(v_binding.approved_sheet #>> '{abilityScores,cha}')::integer;
      IF v_bard_level NOT BETWEEN 1 AND 20 OR v_bard_charisma NOT BETWEEN 3 AND 20 THEN
        RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_REST_SHEET_VALUE_INVALID';
      END IF;
      v_bard_max_uses:=gm_s02.bardic_inspiration_uses_2014(v_bard_charisma);
      v_bard_reset_kind:=CASE WHEN v_bard_level>=5 THEN 'short_or_long_rest' ELSE 'long_rest' END;
      v_bard_refresh:=(v_request_data->>'kind'='long')
        OR (v_request_data->>'kind'='short' AND v_bard_level>=5);

      INSERT INTO gm_s02.class_feature_resources(
        room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,
        source_revision,last_rest_request_id
      ) VALUES (
        v_room.id,v_member,'bardic_inspiration',v_bard_max_uses,v_bard_max_uses,
        v_bard_reset_kind,v_binding.revision,p_request_id
      )
      ON CONFLICT (room_id,member_id,feature_key) DO UPDATE
        SET maximum_uses=EXCLUDED.maximum_uses,
            uses_remaining=CASE WHEN v_bard_refresh
              THEN EXCLUDED.maximum_uses
              ELSE gm_s02.class_feature_resources.uses_remaining END,
            reset_kind=EXCLUDED.reset_kind,
            source_revision=EXCLUDED.source_revision,
            last_rest_request_id=EXCLUDED.last_rest_request_id,
            updated_at=clock_timestamp()
      WHERE gm_s02.class_feature_resources.last_rest_request_id
            IS DISTINCT FROM EXCLUDED.last_rest_request_id;

      SELECT uses_remaining INTO v_bard_remaining
        FROM gm_s02.class_feature_resources
       WHERE room_id=v_room.id AND member_id=v_member
         AND feature_key='bardic_inspiration';
      RETURN v_rest_result || jsonb_build_object(
        'feature_key','bardic_inspiration',
        'maximum_uses',v_bard_max_uses,
        'uses_remaining',coalesce(v_bard_remaining,v_bard_max_uses),
        'reset_kind',v_bard_reset_kind,
        'resource_refreshed',v_bard_refresh
      );
    END;
  END IF;

$bard_branch$;

  -- Run before Paladin/Fighter-specific return branches. Older fixtures that
  -- do not have a Paladin branch still receive this insertion before the
  -- shared class-resource write.
  v_anchor:='  IF v_class=''paladin'' THEN';
  IF position(v_anchor IN v_definition)=0 THEN
    v_anchor:='  INSERT INTO gm_s02.class_feature_resources(';
  END IF;
  IF position(v_anchor IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_REST_BRANCH_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_anchor,v_new||v_anchor);
  EXECUTE v_definition;
END;
$patch_bardic_inspiration_rest$;


ALTER FUNCTION public.s02_bardic_inspiration_grant_v1(text,text,uuid,uuid) OWNER TO postgres;
ALTER FUNCTION public.s02_bardic_inspiration_spend_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bardic_inspiration_grant_v1(text,text,uuid,uuid)
  FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bardic_inspiration_grant_v1(text,text,uuid,uuid)
  TO authenticated;
REVOKE ALL ON FUNCTION public.s02_bardic_inspiration_spend_v1(text,text,uuid,uuid)
  FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bardic_inspiration_spend_v1(text,text,uuid,uuid)
  TO authenticated;

COMMENT ON FUNCTION public.s02_bardic_inspiration_grant_v1(text,text,uuid,uuid)
  IS '2014 Bardic Inspiration grant: consumes one Bard use and the bonus action, and creates one 10-minute ally die after server validation of the 60-foot scene-grid range.';
COMMENT ON FUNCTION public.s02_bardic_inspiration_spend_v1(text,text,uuid,uuid)
  IS 'Adds one active Bardic Inspiration die to the target player’s unresolved S-02 ability check or saving throw before the GM acknowledges the roll; one use per die and per roll.';

NOTIFY pgrst,'reload schema';
COMMIT;

     OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}
  v_total:=(v_result->>'total')::integer;

  SELECT * INTO v_effect
    FROM gm_s02.bardic_inspiration_effects_2014
   WHERE room_id=v_room.id AND target_member_id=v_member
     AND status='active' AND expires_at>clock_timestamp()
   ORDER BY granted_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_NO_ACTIVE_DIE'; END IF;

  v_bonus:=1+floor(random()*v_effect.die_faces)::integer;
  v_total:=v_total+v_bonus;
  v_success:=v_total>=v_dc;
  v_log:=format('Ozan Esini eklendi · d%s [%s] · Yeni toplam %s / ZN %s · %s',
    v_effect.die_faces,v_bonus,v_total,v_dc,
    CASE WHEN v_success THEN 'BAŞARILI' ELSE 'BAŞARISIZ' END);
  v_result:=v_result||jsonb_build_object(
    'total',v_total,'success',v_success,
    'bardic_inspiration_bonus',v_bonus,
    'bardic_inspiration_die_faces',v_effect.die_faces,
    'bardic_inspiration_effect_id',v_effect.id,
    'roll_message',coalesce(v_result->>'roll_message','')||' · '||v_log
  );
  v_output:=v_request.rpc_result||jsonb_build_object('result',v_result);

  UPDATE gm_s02.roll_requests SET rpc_result=v_output
   WHERE room_id=v_room.id AND member_id=v_member
     AND permit_id=v_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=result||jsonb_build_object(
       'total',v_total,'bardic_inspiration_bonus',v_bonus,
       'bardic_inspiration_die_faces',v_effect.die_faces,
       'bardic_inspiration_effect_id',v_effect.id
     )
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_member;

  UPDATE gm_s02.bardic_inspiration_effects_2014
     SET status='consumed',used_at=clock_timestamp(),used_by_receipt_id=p_roll_receipt_id
   WHERE id=v_effect.id AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_EFFECT_SPEND_RACE'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('status','consumed','die_faces',v_effect.die_faces,
         'used_receipt_id',p_roll_receipt_id),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND actor_id=v_member::text
     AND encounter_id=v_effect.encounter_id;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  v_spend_id:=gen_random_uuid();
  INSERT INTO gm_s02.bardic_inspiration_spend_receipts_2014(
    id,room_id,member_id,request_id,inspiration_effect_id,roll_receipt_id,result
  ) VALUES (
    v_spend_id,v_room.id,v_member,p_request_id,v_effect.id,p_roll_receipt_id,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'inspiration_effect_id',v_effect.id,'die_faces',v_effect.die_faces,
      'bonus',v_bonus,'total',v_total,'dc',v_dc,'success',v_success)
  );

  RETURN jsonb_build_object('status','committed','receipt_id',v_spend_id,
    'result',jsonb_build_object('bonus',v_bonus,'die_faces',v_effect.die_faces,
      'total',v_total,'dc',v_dc,'success',v_success,
      'roll_receipt_id',p_roll_receipt_id));
END;
$fn$;


-- Extend the existing unanimous short/long-rest handler without replacing its
-- shared Fighter/Monk paths. This remains compatible with later class branches.
DO $patch_bardic_inspiration_rest$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_anchor text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_apply_class_feature_rest_v1(text,text,text)'::regprocedure),
    E'\r',''
  );

  -- Preserve any earlier class allow-list entries added by Fighter, Paladin,
  -- Barbarian or Monk migrations, then add Bard's canonical IDs.
  v_old:=substring(
    v_definition FROM 'NOT IN[[:space:]]*[(][^)]*fighter[^)]*savasci[^)]*[)]'
  );
  IF v_old IS NULL THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_REST_CLASS_GUARD_ANCHOR_MISSING';
  END IF;
  IF position('bard' IN v_old)=0 AND position('ozan' IN v_old)=0 THEN
    v_new:=regexp_replace(v_old,'\)$',',''bard'',''ozan'')');
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  -- The modern Hit-Dice handler already resets classResources JSON according
  -- to each resource's recharge cadence. This branch synchronizes the private
  -- server resource row and leaves the committed HP/Hit Dice proof intact.
  v_new:=$bard_branch$
  IF v_class IN ('bard','ozan') THEN
    DECLARE
      v_bard_level integer;
      v_bard_charisma integer;
      v_bard_max_uses integer;
      v_bard_reset_kind text;
      v_bard_remaining integer;
      v_bard_refresh boolean;
    BEGIN
      IF coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$'
         OR coalesce(v_binding.approved_sheet #>> '{abilityScores,cha}','') !~ '^[3-9]$|^1[0-9]$|^20$' THEN
        RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_REST_SHEET_INVALID';
      END IF;
      v_bard_level:=(v_binding.approved_sheet->>'level')::integer;
      v_bard_charisma:=(v_binding.approved_sheet #>> '{abilityScores,cha}')::integer;
      IF v_bard_level NOT BETWEEN 1 AND 20 OR v_bard_charisma NOT BETWEEN 3 AND 20 THEN
        RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_REST_SHEET_VALUE_INVALID';
      END IF;
      v_bard_max_uses:=gm_s02.bardic_inspiration_uses_2014(v_bard_charisma);
      v_bard_reset_kind:=CASE WHEN v_bard_level>=5 THEN 'short_or_long_rest' ELSE 'long_rest' END;
      v_bard_refresh:=(v_request_data->>'kind'='long')
        OR (v_request_data->>'kind'='short' AND v_bard_level>=5);

      INSERT INTO gm_s02.class_feature_resources(
        room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,
        source_revision,last_rest_request_id
      ) VALUES (
        v_room.id,v_member,'bardic_inspiration',v_bard_max_uses,v_bard_max_uses,
        v_bard_reset_kind,v_binding.revision,p_request_id
      )
      ON CONFLICT (room_id,member_id,feature_key) DO UPDATE
        SET maximum_uses=EXCLUDED.maximum_uses,
            uses_remaining=CASE WHEN v_bard_refresh
              THEN EXCLUDED.maximum_uses
              ELSE gm_s02.class_feature_resources.uses_remaining END,
            reset_kind=EXCLUDED.reset_kind,
            source_revision=EXCLUDED.source_revision,
            last_rest_request_id=EXCLUDED.last_rest_request_id,
            updated_at=clock_timestamp()
      WHERE gm_s02.class_feature_resources.last_rest_request_id
            IS DISTINCT FROM EXCLUDED.last_rest_request_id;

      SELECT uses_remaining INTO v_bard_remaining
        FROM gm_s02.class_feature_resources
       WHERE room_id=v_room.id AND member_id=v_member
         AND feature_key='bardic_inspiration';
      RETURN v_rest_result || jsonb_build_object(
        'feature_key','bardic_inspiration',
        'maximum_uses',v_bard_max_uses,
        'uses_remaining',coalesce(v_bard_remaining,v_bard_max_uses),
        'reset_kind',v_bard_reset_kind,
        'resource_refreshed',v_bard_refresh
      );
    END;
  END IF;

$bard_branch$;

  -- Run before Paladin/Fighter-specific return branches. Older fixtures that
  -- do not have a Paladin branch still receive this insertion before the
  -- shared class-resource write.
  v_anchor:='  IF v_class=''paladin'' THEN';
  IF position(v_anchor IN v_definition)=0 THEN
    v_anchor:='  INSERT INTO gm_s02.class_feature_resources(';
  END IF;
  IF position(v_anchor IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_REST_BRANCH_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_anchor,v_new||v_anchor);
  EXECUTE v_definition;
END;
$patch_bardic_inspiration_rest$;


ALTER FUNCTION public.s02_bardic_inspiration_grant_v1(text,text,uuid,uuid) OWNER TO postgres;
ALTER FUNCTION public.s02_bardic_inspiration_spend_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bardic_inspiration_grant_v1(text,text,uuid,uuid)
  FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bardic_inspiration_grant_v1(text,text,uuid,uuid)
  TO authenticated;
REVOKE ALL ON FUNCTION public.s02_bardic_inspiration_spend_v1(text,text,uuid,uuid)
  FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bardic_inspiration_spend_v1(text,text,uuid,uuid)
  TO authenticated;

COMMENT ON FUNCTION public.s02_bardic_inspiration_grant_v1(text,text,uuid,uuid)
  IS '2014 Bardic Inspiration grant: consumes one Bard use and the bonus action, and creates one 10-minute ally die after server validation of the 60-foot scene-grid range.';
COMMENT ON FUNCTION public.s02_bardic_inspiration_spend_v1(text,text,uuid,uuid)
  IS 'Adds one active Bardic Inspiration die to the target player’s unresolved S-02 ability check or saving throw before the GM acknowledges the roll; one use per die and per roll.';

NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_CHECK_RESULT_INVALID';
  END IF;
  IF v_result ? 'bardic_inspiration_bonus' THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_NO_ACTIVE_DIE';
  END IF;
  v_dc:=(v_result->>'dc')::integer;
  v_total:=(v_result->>'total')::integer;

  SELECT * INTO v_effect
    FROM gm_s02.bardic_inspiration_effects_2014
   WHERE room_id=v_room.id AND target_member_id=v_member
     AND status='active' AND expires_at>clock_timestamp()
   ORDER BY granted_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_NO_ACTIVE_DIE'; END IF;

  v_bonus:=1+floor(random()*v_effect.die_faces)::integer;
  v_total:=v_total+v_bonus;
  v_success:=v_total>=v_dc;
  v_log:=format('Ozan Esini eklendi · d%s [%s] · Yeni toplam %s / ZN %s · %s',
    v_effect.die_faces,v_bonus,v_total,v_dc,
    CASE WHEN v_success THEN 'BAŞARILI' ELSE 'BAŞARISIZ' END);
  v_result:=v_result||jsonb_build_object(
    'total',v_total,'success',v_success,
    'bardic_inspiration_bonus',v_bonus,
    'bardic_inspiration_die_faces',v_effect.die_faces,
    'bardic_inspiration_effect_id',v_effect.id,
    'roll_message',coalesce(v_result->>'roll_message','')||' · '||v_log
  );
  v_output:=v_request.rpc_result||jsonb_build_object('result',v_result);

  UPDATE gm_s02.roll_requests SET rpc_result=v_output
   WHERE room_id=v_room.id AND member_id=v_member
     AND permit_id=v_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=result||jsonb_build_object(
       'total',v_total,'bardic_inspiration_bonus',v_bonus,
       'bardic_inspiration_die_faces',v_effect.die_faces,
       'bardic_inspiration_effect_id',v_effect.id
     )
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_member;

  UPDATE gm_s02.bardic_inspiration_effects_2014
     SET status='consumed',used_at=clock_timestamp(),used_by_receipt_id=p_roll_receipt_id
   WHERE id=v_effect.id AND status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_EFFECT_SPEND_RACE'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('status','consumed','die_faces',v_effect.die_faces,
         'used_receipt_id',p_roll_receipt_id),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND actor_id=v_member::text
     AND encounter_id=v_effect.encounter_id;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES (v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  v_spend_id:=gen_random_uuid();
  INSERT INTO gm_s02.bardic_inspiration_spend_receipts_2014(
    id,room_id,member_id,request_id,inspiration_effect_id,roll_receipt_id,result
  ) VALUES (
    v_spend_id,v_room.id,v_member,p_request_id,v_effect.id,p_roll_receipt_id,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'inspiration_effect_id',v_effect.id,'die_faces',v_effect.die_faces,
      'bonus',v_bonus,'total',v_total,'dc',v_dc,'success',v_success)
  );

  RETURN jsonb_build_object('status','committed','receipt_id',v_spend_id,
    'result',jsonb_build_object('bonus',v_bonus,'die_faces',v_effect.die_faces,
      'total',v_total,'dc',v_dc,'success',v_success,
      'roll_receipt_id',p_roll_receipt_id));
END;
$fn$;


-- Extend the existing unanimous short/long-rest handler without replacing its
-- shared Fighter/Monk paths. This remains compatible with later class branches.
DO $patch_bardic_inspiration_rest$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_anchor text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_apply_class_feature_rest_v1(text,text,text)'::regprocedure),
    E'\r',''
  );

  -- Preserve any earlier class allow-list entries added by Fighter, Paladin,
  -- Barbarian or Monk migrations, then add Bard's canonical IDs.
  v_old:=substring(
    v_definition FROM 'NOT IN[[:space:]]*[(][^)]*fighter[^)]*savasci[^)]*[)]'
  );
  IF v_old IS NULL THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_REST_CLASS_GUARD_ANCHOR_MISSING';
  END IF;
  IF position('bard' IN v_old)=0 AND position('ozan' IN v_old)=0 THEN
    v_new:=regexp_replace(v_old,'\)$',',''bard'',''ozan'')');
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  -- The modern Hit-Dice handler already resets classResources JSON according
  -- to each resource's recharge cadence. This branch synchronizes the private
  -- server resource row and leaves the committed HP/Hit Dice proof intact.
  v_new:=$bard_branch$
  IF v_class IN ('bard','ozan') THEN
    DECLARE
      v_bard_level integer;
      v_bard_charisma integer;
      v_bard_max_uses integer;
      v_bard_reset_kind text;
      v_bard_remaining integer;
      v_bard_refresh boolean;
    BEGIN
      IF coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$'
         OR coalesce(v_binding.approved_sheet #>> '{abilityScores,cha}','') !~ '^[3-9]$|^1[0-9]$|^20$' THEN
        RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_REST_SHEET_INVALID';
      END IF;
      v_bard_level:=(v_binding.approved_sheet->>'level')::integer;
      v_bard_charisma:=(v_binding.approved_sheet #>> '{abilityScores,cha}')::integer;
      IF v_bard_level NOT BETWEEN 1 AND 20 OR v_bard_charisma NOT BETWEEN 3 AND 20 THEN
        RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_REST_SHEET_VALUE_INVALID';
      END IF;
      v_bard_max_uses:=gm_s02.bardic_inspiration_uses_2014(v_bard_charisma);
      v_bard_reset_kind:=CASE WHEN v_bard_level>=5 THEN 'short_or_long_rest' ELSE 'long_rest' END;
      v_bard_refresh:=(v_request_data->>'kind'='long')
        OR (v_request_data->>'kind'='short' AND v_bard_level>=5);

      INSERT INTO gm_s02.class_feature_resources(
        room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,
        source_revision,last_rest_request_id
      ) VALUES (
        v_room.id,v_member,'bardic_inspiration',v_bard_max_uses,v_bard_max_uses,
        v_bard_reset_kind,v_binding.revision,p_request_id
      )
      ON CONFLICT (room_id,member_id,feature_key) DO UPDATE
        SET maximum_uses=EXCLUDED.maximum_uses,
            uses_remaining=CASE WHEN v_bard_refresh
              THEN EXCLUDED.maximum_uses
              ELSE gm_s02.class_feature_resources.uses_remaining END,
            reset_kind=EXCLUDED.reset_kind,
            source_revision=EXCLUDED.source_revision,
            last_rest_request_id=EXCLUDED.last_rest_request_id,
            updated_at=clock_timestamp()
      WHERE gm_s02.class_feature_resources.last_rest_request_id
            IS DISTINCT FROM EXCLUDED.last_rest_request_id;

      SELECT uses_remaining INTO v_bard_remaining
        FROM gm_s02.class_feature_resources
       WHERE room_id=v_room.id AND member_id=v_member
         AND feature_key='bardic_inspiration';
      RETURN v_rest_result || jsonb_build_object(
        'feature_key','bardic_inspiration',
        'maximum_uses',v_bard_max_uses,
        'uses_remaining',coalesce(v_bard_remaining,v_bard_max_uses),
        'reset_kind',v_bard_reset_kind,
        'resource_refreshed',v_bard_refresh
      );
    END;
  END IF;

$bard_branch$;

  -- Run before Paladin/Fighter-specific return branches. Older fixtures that
  -- do not have a Paladin branch still receive this insertion before the
  -- shared class-resource write.
  v_anchor:='  IF v_class=''paladin'' THEN';
  IF position(v_anchor IN v_definition)=0 THEN
    v_anchor:='  INSERT INTO gm_s02.class_feature_resources(';
  END IF;
  IF position(v_anchor IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARDIC_INSPIRATION_REST_BRANCH_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_anchor,v_new||v_anchor);
  EXECUTE v_definition;
END;
$patch_bardic_inspiration_rest$;


ALTER FUNCTION public.s02_bardic_inspiration_grant_v1(text,text,uuid,uuid) OWNER TO postgres;
ALTER FUNCTION public.s02_bardic_inspiration_spend_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bardic_inspiration_grant_v1(text,text,uuid,uuid)
  FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bardic_inspiration_grant_v1(text,text,uuid,uuid)
  TO authenticated;
REVOKE ALL ON FUNCTION public.s02_bardic_inspiration_spend_v1(text,text,uuid,uuid)
  FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bardic_inspiration_spend_v1(text,text,uuid,uuid)
  TO authenticated;

COMMENT ON FUNCTION public.s02_bardic_inspiration_grant_v1(text,text,uuid,uuid)
  IS '2014 Bardic Inspiration grant: consumes one Bard use and the bonus action, and creates one 10-minute ally die after server validation of the 60-foot scene-grid range.';
COMMENT ON FUNCTION public.s02_bardic_inspiration_spend_v1(text,text,uuid,uuid)
  IS 'Adds one active Bardic Inspiration die to the target player’s unresolved S-02 ability check or saving throw before the GM acknowledges the roll; one use per die and per roll.';

NOTIFY pgrst,'reload schema';
COMMIT;
