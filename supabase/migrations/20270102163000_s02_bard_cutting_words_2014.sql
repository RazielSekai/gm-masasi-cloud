-- D&D 5e 2014 Bard College of Lore: Cutting Words (Keskin Sözler).
-- A Lore Bard may expend a reaction and Bardic Inspiration use after an
-- eligible creature roll, before resolution, with 60-ft sight and hearing checks.
BEGIN;

-- Grid line of sight for Cutting Words: use procedural scene wall segments,
-- not a nonexistent engine API or client-provided visibility flag.
CREATE OR REPLACE FUNCTION gm_scene.line_of_sight_clear_2014(
  p_scene jsonb,
  p_from_x integer,
  p_from_y integer,
  p_to_x integer,
  p_to_y integer
) RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_walls jsonb;
  v_wall jsonb;
  x1 numeric := p_from_x::numeric + 0.5;
  y1 numeric := p_from_y::numeric + 0.5;
  x2 numeric := p_to_x::numeric + 0.5;
  y2 numeric := p_to_y::numeric + 0.5;
  wx1 numeric;
  wy1 numeric;
  wx2 numeric;
  wy2 numeric;
  d1 numeric;
  d2 numeric;
  d3 numeric;
  d4 numeric;
  eps numeric := 0.000001;
BEGIN
  IF p_scene IS NULL OR jsonb_typeof(p_scene) IS DISTINCT FROM 'object'
     OR p_from_x IS NULL OR p_from_y IS NULL
     OR p_to_x IS NULL OR p_to_y IS NULL THEN
    RETURN false;
  END IF;
  v_walls:=coalesce(p_scene #> '{geometry,walls}',p_scene->'walls');
  IF v_walls IS NULL THEN
    RETURN false;
  END IF;
  IF jsonb_typeof(v_walls) IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;

  FOR v_wall IN SELECT value FROM jsonb_array_elements(v_walls)
  LOOP
    IF jsonb_typeof(v_wall) IS DISTINCT FROM 'array'
       OR jsonb_array_length(v_wall)<>4
       OR coalesce(v_wall->>0,'') !~ '^-?[0-9]+([.][0-9]+)?
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  bard_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  target_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  roll_kind text NOT NULL CHECK (roll_kind IN ('ability_check','attack','damage')),
  die_faces integer NOT NULL CHECK (die_faces IN (6,8,10,12)),
  reduction integer NOT NULL CHECK (reduction BETWEEN 1 AND 12),
  result jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (room_id,bard_member_id,request_id),
  UNIQUE (room_id,bard_member_id,roll_receipt_id)
);
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.bard_cutting_words_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_bard_cutting_words_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_roll_kind text,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.bard_cutting_words_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_bard_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_bard_token jsonb;
  v_target_token jsonb;
  v_bard_level integer;
  v_die_faces integer;
  v_uses_remaining integer;
  v_bonus integer;
  v_old_total integer;
  v_new_total integer;
  v_dc integer;
  v_target_ac integer;
  v_natural integer;
  v_old_damage integer;
  v_new_damage integer;
  v_new_hit boolean;
  v_bard_size integer;
  v_target_size integer;
  v_bard_x integer;
  v_bard_y integer;
  v_target_x integer;
  v_target_y integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_distance_data jsonb;
  v_sight boolean;
  v_subclass text;
  v_result jsonb;
  v_output jsonb;
  v_receipt_id uuid;
  v_combat_already_applied boolean:=false;
  v_log text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL
     OR p_roll_kind IS NULL OR p_roll_kind NOT IN ('ability_check','attack','damage') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_existing
    FROM gm_s02.bard_cutting_words_receipts_2014
   WHERE room_id=v_room.id AND bard_member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN jsonb_build_object('status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result,'idempotent_replay',true);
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
  v_subclass:=lower(translate(coalesce(
    v_binding.approved_sheet#>>'{subclass,name}',
    v_binding.approved_sheet->>'subclass',
    v_binding.approved_sheet->>'subclassName',
    v_binding.approved_sheet->>'subclassId',
    v_binding.approved_sheet#>>'{subclasses,bard,name}',
    v_binding.approved_sheet->'subclasses'->>'bard'
  ),'çğıöşü','cgiosu'));
  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('bard','ozan','buyucu ozan')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_REQUIRED';
  END IF;
  v_bard_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_bard_level<3 OR v_bard_level>20
     OR v_subclass NOT IN ('bilgi koleji','bilgi','college of lore','lore college','college-of-lore','college_of_lore','lore') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_LORE_COLLEGE_REQUIRED';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id
     AND member_id<>v_member
     AND request_kind=CASE WHEN p_roll_kind='ability_check' THEN 'check' ELSE 'attack' END
     AND rpc_result->>'receipt_id'=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_ROLL_REQUIRED';
  END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RECEIPT_REQUIRED';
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
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_GM_ALREADY_RESOLVED_ROLL';
  END IF;

  IF v_roll_request.request_kind='attack' AND EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='gm_s02' AND table_name='receipts'
       AND column_name='v5_combat_applied_at'
  ) THEN
    EXECUTE 'SELECT v5_combat_applied_at IS NOT NULL FROM gm_s02.receipts WHERE id=$1'
      INTO v_combat_already_applied USING p_roll_receipt_id;
    IF coalesce(v_combat_already_applied,false) THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBAT_ALREADY_APPLIED';
    END IF;
  END IF;

  v_result:=v_roll_request.rpc_result->'result';
  IF jsonb_typeof(v_result) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RESULT_INVALID';
  END IF;

  IF p_roll_kind='ability_check' THEN
    IF v_roll_request.request_kind<>'check'
       OR position('yetenek kontrolü' IN lower(coalesce(v_result->>'roll_message','')))=0
       OR coalesce(v_result->>'dc','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}$' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ABILITY_CHECK_REQUIRED';
    END IF;
    v_dc:=(v_result->>'dc')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSIF p_roll_kind='attack' THEN
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR coalesce(v_result->>'target_ac','') !~ '^[0-9]{1,3}$'
       OR coalesce(v_result->>'natural','') !~ '^(1[0-9]|[1-9])
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind='ability_check' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_distance_data:=public.s02_scene_grid_distance_v1(
    v_room.room_code,v_room.invite_key,v_room.gm_key,
    v_member::text,v_roll_request.member_id::text
  );
  IF v_distance_data->>'status'<>'ok'
     OR coalesce(v_distance_data->>'distance_feet','') !~ '^[0-9]+
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a creature the Bard can see within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR v_result->>'damage_applied'<>'false'
       OR v_result ? 'cutting_words_reduction'
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_wall->>1,'') !~ '^-?[0-9]+([.][0-9]+)?
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  bard_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  target_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  roll_kind text NOT NULL CHECK (roll_kind IN ('ability_check','attack','damage')),
  die_faces integer NOT NULL CHECK (die_faces IN (6,8,10,12)),
  reduction integer NOT NULL CHECK (reduction BETWEEN 1 AND 12),
  result jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (room_id,bard_member_id,request_id),
  UNIQUE (room_id,bard_member_id,roll_receipt_id)
);
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.bard_cutting_words_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_bard_cutting_words_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_roll_kind text,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.bard_cutting_words_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_bard_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_bard_token jsonb;
  v_target_token jsonb;
  v_bard_level integer;
  v_die_faces integer;
  v_uses_remaining integer;
  v_bonus integer;
  v_old_total integer;
  v_new_total integer;
  v_dc integer;
  v_target_ac integer;
  v_natural integer;
  v_old_damage integer;
  v_new_damage integer;
  v_new_hit boolean;
  v_bard_size integer;
  v_target_size integer;
  v_bard_x integer;
  v_bard_y integer;
  v_target_x integer;
  v_target_y integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
  v_subclass text;
  v_result jsonb;
  v_output jsonb;
  v_receipt_id uuid;
  v_combat_already_applied boolean:=false;
  v_log text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL
     OR p_roll_kind IS NULL OR p_roll_kind NOT IN ('ability_check','attack','damage') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_existing
    FROM gm_s02.bard_cutting_words_receipts_2014
   WHERE room_id=v_room.id AND bard_member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN jsonb_build_object('status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result,'idempotent_replay',true);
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
  v_subclass:=lower(translate(coalesce(
    v_binding.approved_sheet->>'subclass',
    v_binding.approved_sheet->>'subclassName',
    v_binding.approved_sheet->'subclasses'->>'bard'
  ),'çğıöşü','cgiosu'));
  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('bard','ozan','buyucu ozan')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_REQUIRED';
  END IF;
  v_bard_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_bard_level<3 OR v_bard_level>20
     OR v_subclass NOT IN ('bilgi koleji','bilgi','college of lore','lore college','lore') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_LORE_COLLEGE_REQUIRED';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id
     AND member_id<>v_member
     AND request_kind=CASE WHEN p_roll_kind='ability_check' THEN 'check' ELSE 'attack' END
     AND rpc_result->>'receipt_id'=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_ROLL_REQUIRED';
  END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RECEIPT_REQUIRED';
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
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_GM_ALREADY_RESOLVED_ROLL';
  END IF;

  IF v_roll_request.request_kind='attack' AND EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='gm_s02' AND table_name='receipts'
       AND column_name='v5_combat_applied_at'
  ) THEN
    EXECUTE 'SELECT v5_combat_applied_at IS NOT NULL FROM gm_s02.receipts WHERE id=$1'
      INTO v_combat_already_applied USING p_roll_receipt_id;
    IF coalesce(v_combat_already_applied,false) THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBAT_ALREADY_APPLIED';
    END IF;
  END IF;

  v_result:=v_roll_request.rpc_result->'result';
  IF jsonb_typeof(v_result) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RESULT_INVALID';
  END IF;

  IF p_roll_kind='ability_check' THEN
    IF v_roll_request.request_kind<>'check'
       OR position('yetenek kontrolü' IN lower(coalesce(v_result->>'roll_message','')))=0
       OR coalesce(v_result->>'dc','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}$' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ABILITY_CHECK_REQUIRED';
    END IF;
    v_dc:=(v_result->>'dc')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSIF p_roll_kind='attack' THEN
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR coalesce(v_result->>'target_ac','') !~ '^[0-9]{1,3}$'
       OR coalesce(v_result->>'natural','') !~ '^(1[0-9]|[1-9])
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR v_result->>'damage_applied'<>'false'
       OR v_result ? 'cutting_words_reduction'
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_wall->>2,'') !~ '^-?[0-9]+([.][0-9]+)?
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  bard_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  target_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  roll_kind text NOT NULL CHECK (roll_kind IN ('ability_check','attack','damage')),
  die_faces integer NOT NULL CHECK (die_faces IN (6,8,10,12)),
  reduction integer NOT NULL CHECK (reduction BETWEEN 1 AND 12),
  result jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (room_id,bard_member_id,request_id),
  UNIQUE (room_id,bard_member_id,roll_receipt_id)
);
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.bard_cutting_words_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_bard_cutting_words_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_roll_kind text,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.bard_cutting_words_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_bard_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_bard_token jsonb;
  v_target_token jsonb;
  v_bard_level integer;
  v_die_faces integer;
  v_uses_remaining integer;
  v_bonus integer;
  v_old_total integer;
  v_new_total integer;
  v_dc integer;
  v_target_ac integer;
  v_natural integer;
  v_old_damage integer;
  v_new_damage integer;
  v_new_hit boolean;
  v_bard_size integer;
  v_target_size integer;
  v_bard_x integer;
  v_bard_y integer;
  v_target_x integer;
  v_target_y integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
  v_subclass text;
  v_result jsonb;
  v_output jsonb;
  v_receipt_id uuid;
  v_combat_already_applied boolean:=false;
  v_log text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL
     OR p_roll_kind IS NULL OR p_roll_kind NOT IN ('ability_check','attack','damage') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_existing
    FROM gm_s02.bard_cutting_words_receipts_2014
   WHERE room_id=v_room.id AND bard_member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN jsonb_build_object('status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result,'idempotent_replay',true);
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
  v_subclass:=lower(translate(coalesce(
    v_binding.approved_sheet->>'subclass',
    v_binding.approved_sheet->>'subclassName',
    v_binding.approved_sheet->'subclasses'->>'bard'
  ),'çğıöşü','cgiosu'));
  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('bard','ozan','buyucu ozan')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_REQUIRED';
  END IF;
  v_bard_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_bard_level<3 OR v_bard_level>20
     OR v_subclass NOT IN ('bilgi koleji','bilgi','college of lore','lore college','lore') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_LORE_COLLEGE_REQUIRED';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id
     AND member_id<>v_member
     AND request_kind=CASE WHEN p_roll_kind='ability_check' THEN 'check' ELSE 'attack' END
     AND rpc_result->>'receipt_id'=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_ROLL_REQUIRED';
  END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RECEIPT_REQUIRED';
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
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_GM_ALREADY_RESOLVED_ROLL';
  END IF;

  IF v_roll_request.request_kind='attack' AND EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='gm_s02' AND table_name='receipts'
       AND column_name='v5_combat_applied_at'
  ) THEN
    EXECUTE 'SELECT v5_combat_applied_at IS NOT NULL FROM gm_s02.receipts WHERE id=$1'
      INTO v_combat_already_applied USING p_roll_receipt_id;
    IF coalesce(v_combat_already_applied,false) THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBAT_ALREADY_APPLIED';
    END IF;
  END IF;

  v_result:=v_roll_request.rpc_result->'result';
  IF jsonb_typeof(v_result) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RESULT_INVALID';
  END IF;

  IF p_roll_kind='ability_check' THEN
    IF v_roll_request.request_kind<>'check'
       OR position('yetenek kontrolü' IN lower(coalesce(v_result->>'roll_message','')))=0
       OR coalesce(v_result->>'dc','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}$' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ABILITY_CHECK_REQUIRED';
    END IF;
    v_dc:=(v_result->>'dc')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSIF p_roll_kind='attack' THEN
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR coalesce(v_result->>'target_ac','') !~ '^[0-9]{1,3}$'
       OR coalesce(v_result->>'natural','') !~ '^(1[0-9]|[1-9])
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR v_result->>'damage_applied'<>'false'
       OR v_result ? 'cutting_words_reduction'
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_wall->>3,'') !~ '^-?[0-9]+([.][0-9]+)?
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  bard_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  target_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  roll_kind text NOT NULL CHECK (roll_kind IN ('ability_check','attack','damage')),
  die_faces integer NOT NULL CHECK (die_faces IN (6,8,10,12)),
  reduction integer NOT NULL CHECK (reduction BETWEEN 1 AND 12),
  result jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (room_id,bard_member_id,request_id),
  UNIQUE (room_id,bard_member_id,roll_receipt_id)
);
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.bard_cutting_words_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_bard_cutting_words_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_roll_kind text,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.bard_cutting_words_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_bard_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_bard_token jsonb;
  v_target_token jsonb;
  v_bard_level integer;
  v_die_faces integer;
  v_uses_remaining integer;
  v_bonus integer;
  v_old_total integer;
  v_new_total integer;
  v_dc integer;
  v_target_ac integer;
  v_natural integer;
  v_old_damage integer;
  v_new_damage integer;
  v_new_hit boolean;
  v_bard_size integer;
  v_target_size integer;
  v_bard_x integer;
  v_bard_y integer;
  v_target_x integer;
  v_target_y integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
  v_subclass text;
  v_result jsonb;
  v_output jsonb;
  v_receipt_id uuid;
  v_combat_already_applied boolean:=false;
  v_log text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL
     OR p_roll_kind IS NULL OR p_roll_kind NOT IN ('ability_check','attack','damage') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_existing
    FROM gm_s02.bard_cutting_words_receipts_2014
   WHERE room_id=v_room.id AND bard_member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN jsonb_build_object('status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result,'idempotent_replay',true);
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
  v_subclass:=lower(translate(coalesce(
    v_binding.approved_sheet->>'subclass',
    v_binding.approved_sheet->>'subclassName',
    v_binding.approved_sheet->'subclasses'->>'bard'
  ),'çğıöşü','cgiosu'));
  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('bard','ozan','buyucu ozan')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_REQUIRED';
  END IF;
  v_bard_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_bard_level<3 OR v_bard_level>20
     OR v_subclass NOT IN ('bilgi koleji','bilgi','college of lore','lore college','lore') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_LORE_COLLEGE_REQUIRED';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id
     AND member_id<>v_member
     AND request_kind=CASE WHEN p_roll_kind='ability_check' THEN 'check' ELSE 'attack' END
     AND rpc_result->>'receipt_id'=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_ROLL_REQUIRED';
  END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RECEIPT_REQUIRED';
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
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_GM_ALREADY_RESOLVED_ROLL';
  END IF;

  IF v_roll_request.request_kind='attack' AND EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='gm_s02' AND table_name='receipts'
       AND column_name='v5_combat_applied_at'
  ) THEN
    EXECUTE 'SELECT v5_combat_applied_at IS NOT NULL FROM gm_s02.receipts WHERE id=$1'
      INTO v_combat_already_applied USING p_roll_receipt_id;
    IF coalesce(v_combat_already_applied,false) THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBAT_ALREADY_APPLIED';
    END IF;
  END IF;

  v_result:=v_roll_request.rpc_result->'result';
  IF jsonb_typeof(v_result) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RESULT_INVALID';
  END IF;

  IF p_roll_kind='ability_check' THEN
    IF v_roll_request.request_kind<>'check'
       OR position('yetenek kontrolü' IN lower(coalesce(v_result->>'roll_message','')))=0
       OR coalesce(v_result->>'dc','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}$' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ABILITY_CHECK_REQUIRED';
    END IF;
    v_dc:=(v_result->>'dc')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSIF p_roll_kind='attack' THEN
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR coalesce(v_result->>'target_ac','') !~ '^[0-9]{1,3}$'
       OR coalesce(v_result->>'natural','') !~ '^(1[0-9]|[1-9])
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR v_result->>'damage_applied'<>'false'
       OR v_result ? 'cutting_words_reduction'
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
      CONTINUE;
    END IF;
    wx1:=(v_wall->>0)::numeric; wy1:=(v_wall->>1)::numeric;
    wx2:=(v_wall->>2)::numeric; wy2:=(v_wall->>3)::numeric;

    -- Signed areas (orientations) for two closed line segments.
    d1:=(x2-x1)*(wy1-y1)-(y2-y1)*(wx1-x1);
    d2:=(x2-x1)*(wy2-y1)-(y2-y1)*(wx2-x1);
    d3:=(wx2-wx1)*(y1-wy1)-(wy2-wy1)*(x1-wx1);
    d4:=(wx2-wx1)*(y2-wy1)-(wy2-wy1)*(x2-wx1);
    IF ((d1>eps AND d2< -eps) OR (d1< -eps AND d2>eps))
       AND ((d3>eps AND d4< -eps) OR (d3< -eps AND d4>eps)) THEN
      RETURN false;
    END IF;
  END LOOP;
  RETURN true;
END;
$fn$;
ALTER FUNCTION gm_scene.line_of_sight_clear_2014(jsonb,integer,integer,integer,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.line_of_sight_clear_2014(jsonb,integer,integer,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE gm_s02.bard_cutting_words_receipts_2014 (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  bard_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  target_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  roll_kind text NOT NULL CHECK (roll_kind IN ('ability_check','attack','damage')),
  die_faces integer NOT NULL CHECK (die_faces IN (6,8,10,12)),
  reduction integer NOT NULL CHECK (reduction BETWEEN 1 AND 12),
  result jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (room_id,bard_member_id,request_id),
  UNIQUE (room_id,bard_member_id,roll_receipt_id)
);
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.bard_cutting_words_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_bard_cutting_words_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_roll_kind text,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.bard_cutting_words_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_bard_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_bard_token jsonb;
  v_target_token jsonb;
  v_bard_level integer;
  v_die_faces integer;
  v_uses_remaining integer;
  v_bonus integer;
  v_old_total integer;
  v_new_total integer;
  v_dc integer;
  v_target_ac integer;
  v_natural integer;
  v_old_damage integer;
  v_new_damage integer;
  v_new_hit boolean;
  v_bard_size integer;
  v_target_size integer;
  v_bard_x integer;
  v_bard_y integer;
  v_target_x integer;
  v_target_y integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
  v_subclass text;
  v_result jsonb;
  v_output jsonb;
  v_receipt_id uuid;
  v_combat_already_applied boolean:=false;
  v_log text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL
     OR p_roll_kind IS NULL OR p_roll_kind NOT IN ('ability_check','attack','damage') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_existing
    FROM gm_s02.bard_cutting_words_receipts_2014
   WHERE room_id=v_room.id AND bard_member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN jsonb_build_object('status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result,'idempotent_replay',true);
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
  v_subclass:=lower(translate(coalesce(
    v_binding.approved_sheet->>'subclass',
    v_binding.approved_sheet->>'subclassName',
    v_binding.approved_sheet->'subclasses'->>'bard'
  ),'çğıöşü','cgiosu'));
  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('bard','ozan','buyucu ozan')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_REQUIRED';
  END IF;
  v_bard_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_bard_level<3 OR v_bard_level>20
     OR v_subclass NOT IN ('bilgi koleji','bilgi','college of lore','lore college','lore') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_LORE_COLLEGE_REQUIRED';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id
     AND member_id<>v_member
     AND request_kind=CASE WHEN p_roll_kind='ability_check' THEN 'check' ELSE 'attack' END
     AND rpc_result->>'receipt_id'=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_ROLL_REQUIRED';
  END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RECEIPT_REQUIRED';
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
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_GM_ALREADY_RESOLVED_ROLL';
  END IF;

  IF v_roll_request.request_kind='attack' AND EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='gm_s02' AND table_name='receipts'
       AND column_name='v5_combat_applied_at'
  ) THEN
    EXECUTE 'SELECT v5_combat_applied_at IS NOT NULL FROM gm_s02.receipts WHERE id=$1'
      INTO v_combat_already_applied USING p_roll_receipt_id;
    IF coalesce(v_combat_already_applied,false) THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBAT_ALREADY_APPLIED';
    END IF;
  END IF;

  v_result:=v_roll_request.rpc_result->'result';
  IF jsonb_typeof(v_result) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RESULT_INVALID';
  END IF;

  IF p_roll_kind='ability_check' THEN
    IF v_roll_request.request_kind<>'check'
       OR position('yetenek kontrolü' IN lower(coalesce(v_result->>'roll_message','')))=0
       OR coalesce(v_result->>'dc','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}$' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ABILITY_CHECK_REQUIRED';
    END IF;
    v_dc:=(v_result->>'dc')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSIF p_roll_kind='attack' THEN
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR coalesce(v_result->>'target_ac','') !~ '^[0-9]{1,3}$'
       OR coalesce(v_result->>'natural','') !~ '^(1[0-9]|[1-9])
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR v_result->>'damage_applied'<>'false'
       OR v_result ? 'cutting_words_reduction'
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_DISTANCE_INVALID';
  END IF;
  v_distance_ft:=(v_distance_data->>'distance_feet')::integer;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a creature the Bard can see within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR v_result->>'damage_applied'<>'false'
       OR v_result ? 'cutting_words_reduction'
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_wall->>1,'') !~ '^-?[0-9]+([.][0-9]+)?
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  bard_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  target_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  roll_kind text NOT NULL CHECK (roll_kind IN ('ability_check','attack','damage')),
  die_faces integer NOT NULL CHECK (die_faces IN (6,8,10,12)),
  reduction integer NOT NULL CHECK (reduction BETWEEN 1 AND 12),
  result jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (room_id,bard_member_id,request_id),
  UNIQUE (room_id,bard_member_id,roll_receipt_id)
);
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.bard_cutting_words_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_bard_cutting_words_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_roll_kind text,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.bard_cutting_words_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_bard_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_bard_token jsonb;
  v_target_token jsonb;
  v_bard_level integer;
  v_die_faces integer;
  v_uses_remaining integer;
  v_bonus integer;
  v_old_total integer;
  v_new_total integer;
  v_dc integer;
  v_target_ac integer;
  v_natural integer;
  v_old_damage integer;
  v_new_damage integer;
  v_new_hit boolean;
  v_bard_size integer;
  v_target_size integer;
  v_bard_x integer;
  v_bard_y integer;
  v_target_x integer;
  v_target_y integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
  v_subclass text;
  v_result jsonb;
  v_output jsonb;
  v_receipt_id uuid;
  v_combat_already_applied boolean:=false;
  v_log text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL
     OR p_roll_kind IS NULL OR p_roll_kind NOT IN ('ability_check','attack','damage') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_existing
    FROM gm_s02.bard_cutting_words_receipts_2014
   WHERE room_id=v_room.id AND bard_member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN jsonb_build_object('status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result,'idempotent_replay',true);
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
  v_subclass:=lower(translate(coalesce(
    v_binding.approved_sheet->>'subclass',
    v_binding.approved_sheet->>'subclassName',
    v_binding.approved_sheet->'subclasses'->>'bard'
  ),'çğıöşü','cgiosu'));
  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('bard','ozan','buyucu ozan')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_REQUIRED';
  END IF;
  v_bard_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_bard_level<3 OR v_bard_level>20
     OR v_subclass NOT IN ('bilgi koleji','bilgi','college of lore','lore college','lore') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_LORE_COLLEGE_REQUIRED';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id
     AND member_id<>v_member
     AND request_kind=CASE WHEN p_roll_kind='ability_check' THEN 'check' ELSE 'attack' END
     AND rpc_result->>'receipt_id'=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_ROLL_REQUIRED';
  END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RECEIPT_REQUIRED';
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
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_GM_ALREADY_RESOLVED_ROLL';
  END IF;

  IF v_roll_request.request_kind='attack' AND EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='gm_s02' AND table_name='receipts'
       AND column_name='v5_combat_applied_at'
  ) THEN
    EXECUTE 'SELECT v5_combat_applied_at IS NOT NULL FROM gm_s02.receipts WHERE id=$1'
      INTO v_combat_already_applied USING p_roll_receipt_id;
    IF coalesce(v_combat_already_applied,false) THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBAT_ALREADY_APPLIED';
    END IF;
  END IF;

  v_result:=v_roll_request.rpc_result->'result';
  IF jsonb_typeof(v_result) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RESULT_INVALID';
  END IF;

  IF p_roll_kind='ability_check' THEN
    IF v_roll_request.request_kind<>'check'
       OR position('yetenek kontrolü' IN lower(coalesce(v_result->>'roll_message','')))=0
       OR coalesce(v_result->>'dc','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}$' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ABILITY_CHECK_REQUIRED';
    END IF;
    v_dc:=(v_result->>'dc')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSIF p_roll_kind='attack' THEN
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR coalesce(v_result->>'target_ac','') !~ '^[0-9]{1,3}$'
       OR coalesce(v_result->>'natural','') !~ '^(1[0-9]|[1-9])
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR v_result->>'damage_applied'<>'false'
       OR v_result ? 'cutting_words_reduction'
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_wall->>2,'') !~ '^-?[0-9]+([.][0-9]+)?
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  bard_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  target_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  roll_kind text NOT NULL CHECK (roll_kind IN ('ability_check','attack','damage')),
  die_faces integer NOT NULL CHECK (die_faces IN (6,8,10,12)),
  reduction integer NOT NULL CHECK (reduction BETWEEN 1 AND 12),
  result jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (room_id,bard_member_id,request_id),
  UNIQUE (room_id,bard_member_id,roll_receipt_id)
);
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.bard_cutting_words_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_bard_cutting_words_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_roll_kind text,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.bard_cutting_words_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_bard_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_bard_token jsonb;
  v_target_token jsonb;
  v_bard_level integer;
  v_die_faces integer;
  v_uses_remaining integer;
  v_bonus integer;
  v_old_total integer;
  v_new_total integer;
  v_dc integer;
  v_target_ac integer;
  v_natural integer;
  v_old_damage integer;
  v_new_damage integer;
  v_new_hit boolean;
  v_bard_size integer;
  v_target_size integer;
  v_bard_x integer;
  v_bard_y integer;
  v_target_x integer;
  v_target_y integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
  v_subclass text;
  v_result jsonb;
  v_output jsonb;
  v_receipt_id uuid;
  v_combat_already_applied boolean:=false;
  v_log text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL
     OR p_roll_kind IS NULL OR p_roll_kind NOT IN ('ability_check','attack','damage') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_existing
    FROM gm_s02.bard_cutting_words_receipts_2014
   WHERE room_id=v_room.id AND bard_member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN jsonb_build_object('status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result,'idempotent_replay',true);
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
  v_subclass:=lower(translate(coalesce(
    v_binding.approved_sheet->>'subclass',
    v_binding.approved_sheet->>'subclassName',
    v_binding.approved_sheet->'subclasses'->>'bard'
  ),'çğıöşü','cgiosu'));
  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('bard','ozan','buyucu ozan')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_REQUIRED';
  END IF;
  v_bard_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_bard_level<3 OR v_bard_level>20
     OR v_subclass NOT IN ('bilgi koleji','bilgi','college of lore','lore college','lore') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_LORE_COLLEGE_REQUIRED';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id
     AND member_id<>v_member
     AND request_kind=CASE WHEN p_roll_kind='ability_check' THEN 'check' ELSE 'attack' END
     AND rpc_result->>'receipt_id'=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_ROLL_REQUIRED';
  END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RECEIPT_REQUIRED';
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
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_GM_ALREADY_RESOLVED_ROLL';
  END IF;

  IF v_roll_request.request_kind='attack' AND EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='gm_s02' AND table_name='receipts'
       AND column_name='v5_combat_applied_at'
  ) THEN
    EXECUTE 'SELECT v5_combat_applied_at IS NOT NULL FROM gm_s02.receipts WHERE id=$1'
      INTO v_combat_already_applied USING p_roll_receipt_id;
    IF coalesce(v_combat_already_applied,false) THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBAT_ALREADY_APPLIED';
    END IF;
  END IF;

  v_result:=v_roll_request.rpc_result->'result';
  IF jsonb_typeof(v_result) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RESULT_INVALID';
  END IF;

  IF p_roll_kind='ability_check' THEN
    IF v_roll_request.request_kind<>'check'
       OR position('yetenek kontrolü' IN lower(coalesce(v_result->>'roll_message','')))=0
       OR coalesce(v_result->>'dc','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}$' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ABILITY_CHECK_REQUIRED';
    END IF;
    v_dc:=(v_result->>'dc')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSIF p_roll_kind='attack' THEN
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR coalesce(v_result->>'target_ac','') !~ '^[0-9]{1,3}$'
       OR coalesce(v_result->>'natural','') !~ '^(1[0-9]|[1-9])
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR v_result->>'damage_applied'<>'false'
       OR v_result ? 'cutting_words_reduction'
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_wall->>3,'') !~ '^-?[0-9]+([.][0-9]+)?
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  bard_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  target_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  roll_kind text NOT NULL CHECK (roll_kind IN ('ability_check','attack','damage')),
  die_faces integer NOT NULL CHECK (die_faces IN (6,8,10,12)),
  reduction integer NOT NULL CHECK (reduction BETWEEN 1 AND 12),
  result jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (room_id,bard_member_id,request_id),
  UNIQUE (room_id,bard_member_id,roll_receipt_id)
);
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.bard_cutting_words_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_bard_cutting_words_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_roll_kind text,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.bard_cutting_words_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_bard_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_bard_token jsonb;
  v_target_token jsonb;
  v_bard_level integer;
  v_die_faces integer;
  v_uses_remaining integer;
  v_bonus integer;
  v_old_total integer;
  v_new_total integer;
  v_dc integer;
  v_target_ac integer;
  v_natural integer;
  v_old_damage integer;
  v_new_damage integer;
  v_new_hit boolean;
  v_bard_size integer;
  v_target_size integer;
  v_bard_x integer;
  v_bard_y integer;
  v_target_x integer;
  v_target_y integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
  v_subclass text;
  v_result jsonb;
  v_output jsonb;
  v_receipt_id uuid;
  v_combat_already_applied boolean:=false;
  v_log text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL
     OR p_roll_kind IS NULL OR p_roll_kind NOT IN ('ability_check','attack','damage') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_existing
    FROM gm_s02.bard_cutting_words_receipts_2014
   WHERE room_id=v_room.id AND bard_member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN jsonb_build_object('status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result,'idempotent_replay',true);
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
  v_subclass:=lower(translate(coalesce(
    v_binding.approved_sheet->>'subclass',
    v_binding.approved_sheet->>'subclassName',
    v_binding.approved_sheet->'subclasses'->>'bard'
  ),'çğıöşü','cgiosu'));
  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('bard','ozan','buyucu ozan')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_REQUIRED';
  END IF;
  v_bard_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_bard_level<3 OR v_bard_level>20
     OR v_subclass NOT IN ('bilgi koleji','bilgi','college of lore','lore college','lore') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_LORE_COLLEGE_REQUIRED';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id
     AND member_id<>v_member
     AND request_kind=CASE WHEN p_roll_kind='ability_check' THEN 'check' ELSE 'attack' END
     AND rpc_result->>'receipt_id'=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_ROLL_REQUIRED';
  END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RECEIPT_REQUIRED';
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
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_GM_ALREADY_RESOLVED_ROLL';
  END IF;

  IF v_roll_request.request_kind='attack' AND EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='gm_s02' AND table_name='receipts'
       AND column_name='v5_combat_applied_at'
  ) THEN
    EXECUTE 'SELECT v5_combat_applied_at IS NOT NULL FROM gm_s02.receipts WHERE id=$1'
      INTO v_combat_already_applied USING p_roll_receipt_id;
    IF coalesce(v_combat_already_applied,false) THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBAT_ALREADY_APPLIED';
    END IF;
  END IF;

  v_result:=v_roll_request.rpc_result->'result';
  IF jsonb_typeof(v_result) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RESULT_INVALID';
  END IF;

  IF p_roll_kind='ability_check' THEN
    IF v_roll_request.request_kind<>'check'
       OR position('yetenek kontrolü' IN lower(coalesce(v_result->>'roll_message','')))=0
       OR coalesce(v_result->>'dc','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}$' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ABILITY_CHECK_REQUIRED';
    END IF;
    v_dc:=(v_result->>'dc')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSIF p_roll_kind='attack' THEN
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR coalesce(v_result->>'target_ac','') !~ '^[0-9]{1,3}$'
       OR coalesce(v_result->>'natural','') !~ '^(1[0-9]|[1-9])
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR v_result->>'damage_applied'<>'false'
       OR v_result ? 'cutting_words_reduction'
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
      CONTINUE;
    END IF;
    wx1:=(v_wall->>0)::numeric; wy1:=(v_wall->>1)::numeric;
    wx2:=(v_wall->>2)::numeric; wy2:=(v_wall->>3)::numeric;

    -- Signed areas (orientations) for two closed line segments.
    d1:=(x2-x1)*(wy1-y1)-(y2-y1)*(wx1-x1);
    d2:=(x2-x1)*(wy2-y1)-(y2-y1)*(wx2-x1);
    d3:=(wx2-wx1)*(y1-wy1)-(wy2-wy1)*(x1-wx1);
    d4:=(wx2-wx1)*(y2-wy1)-(wy2-wy1)*(x2-wx1);
    IF ((d1>eps AND d2< -eps) OR (d1< -eps AND d2>eps))
       AND ((d3>eps AND d4< -eps) OR (d3< -eps AND d4>eps)) THEN
      RETURN false;
    END IF;
  END LOOP;
  RETURN true;
END;
$fn$;
ALTER FUNCTION gm_scene.line_of_sight_clear_2014(jsonb,integer,integer,integer,integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.line_of_sight_clear_2014(jsonb,integer,integer,integer,integer)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE gm_s02.bard_cutting_words_receipts_2014 (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  bard_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  target_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  roll_kind text NOT NULL CHECK (roll_kind IN ('ability_check','attack','damage')),
  die_faces integer NOT NULL CHECK (die_faces IN (6,8,10,12)),
  reduction integer NOT NULL CHECK (reduction BETWEEN 1 AND 12),
  result jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (room_id,bard_member_id,request_id),
  UNIQUE (room_id,bard_member_id,roll_receipt_id)
);
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.bard_cutting_words_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.bard_cutting_words_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_bard_cutting_words_v1(
  p_code text,
  p_invite text,
  p_roll_receipt_id uuid,
  p_roll_kind text,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.bard_cutting_words_receipts_2014%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_bard_state gm_combat.combatant_states%ROWTYPE;
  v_target_state gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_bard_token jsonb;
  v_target_token jsonb;
  v_bard_level integer;
  v_die_faces integer;
  v_uses_remaining integer;
  v_bonus integer;
  v_old_total integer;
  v_new_total integer;
  v_dc integer;
  v_target_ac integer;
  v_natural integer;
  v_old_damage integer;
  v_new_damage integer;
  v_new_hit boolean;
  v_bard_size integer;
  v_target_size integer;
  v_bard_x integer;
  v_bard_y integer;
  v_target_x integer;
  v_target_y integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_sight boolean;
  v_subclass text;
  v_result jsonb;
  v_output jsonb;
  v_receipt_id uuid;
  v_combat_already_applied boolean:=false;
  v_log text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL
     OR p_roll_kind IS NULL OR p_roll_kind NOT IN ('ability_check','attack','damage') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_existing
    FROM gm_s02.bard_cutting_words_receipts_2014
   WHERE room_id=v_room.id AND bard_member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN jsonb_build_object('status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result,'idempotent_replay',true);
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
  v_subclass:=lower(translate(coalesce(
    v_binding.approved_sheet->>'subclass',
    v_binding.approved_sheet->>'subclassName',
    v_binding.approved_sheet->'subclasses'->>'bard'
  ),'çğıöşü','cgiosu'));
  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('bard','ozan','buyucu ozan')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_REQUIRED';
  END IF;
  v_bard_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_bard_level<3 OR v_bard_level>20
     OR v_subclass NOT IN ('bilgi koleji','bilgi','college of lore','lore college','lore') THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_LORE_COLLEGE_REQUIRED';
  END IF;

  SELECT * INTO v_roll_request
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id
     AND member_id<>v_member
     AND request_kind=CASE WHEN p_roll_kind='ability_check' THEN 'check' ELSE 'attack' END
     AND rpc_result->>'receipt_id'=p_roll_receipt_id::text
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_ROLL_REQUIRED';
  END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RECEIPT_REQUIRED';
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
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_GM_ALREADY_RESOLVED_ROLL';
  END IF;

  IF v_roll_request.request_kind='attack' AND EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='gm_s02' AND table_name='receipts'
       AND column_name='v5_combat_applied_at'
  ) THEN
    EXECUTE 'SELECT v5_combat_applied_at IS NOT NULL FROM gm_s02.receipts WHERE id=$1'
      INTO v_combat_already_applied USING p_roll_receipt_id;
    IF coalesce(v_combat_already_applied,false) THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBAT_ALREADY_APPLIED';
    END IF;
  END IF;

  v_result:=v_roll_request.rpc_result->'result';
  IF jsonb_typeof(v_result) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ROLL_RESULT_INVALID';
  END IF;

  IF p_roll_kind='ability_check' THEN
    IF v_roll_request.request_kind<>'check'
       OR position('yetenek kontrolü' IN lower(coalesce(v_result->>'roll_message','')))=0
       OR coalesce(v_result->>'dc','') !~ '^[0-9]{1,2}$'
       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}$' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ABILITY_CHECK_REQUIRED';
    END IF;
    v_dc:=(v_result->>'dc')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSIF p_roll_kind='attack' THEN
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR coalesce(v_result->>'target_ac','') !~ '^[0-9]{1,3}$'
       OR coalesce(v_result->>'natural','') !~ '^(1[0-9]|[1-9])
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;

       OR v_result->>'damage_applied'<>'false'
       OR v_result ? 'cutting_words_reduction'
       OR v_result ? 'cutting_words_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ATTACK_ROLL_INVALID';
    END IF;
    v_target_ac:=(v_result->>'target_ac')::integer;
    v_natural:=(v_result->>'natural')::integer;
    v_old_total:=(v_result->>'total')::integer;
  ELSE
    IF v_roll_request.request_kind<>'attack'
       OR v_result->>'roll_kind'<>'weapon_attack'
       OR v_result->>'hit'<>'true'
       OR v_result->>'damage_applied'<>'false'
       OR coalesce(v_result->>'damage_total','') !~ '^[0-9]{1,5}$'
       OR v_result ? 'cutting_words_damage_reduction' THEN
      RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_DAMAGE_ROLL_INVALID';
    END IF;
    v_old_damage:=(v_result->>'damage_total')::integer;
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND (p_roll_kind<>'attack' OR encounter_id=(v_result->>'encounter_id')::uuid)
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTIVE_ENCOUNTER_REQUIRED'; END IF;

  SELECT * INTO v_bard_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  SELECT * INTO v_target_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_roll_request.member_id::text
   FOR UPDATE;
  IF v_bard_state.actor_id IS NULL OR v_target_state.actor_id IS NULL
     OR v_bard_state.hit_points<=0 OR v_target_state.hit_points<=0 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_COMBATANTS_REQUIRED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_bard_state.conditions)='array'
        THEN v_bard_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','blinded',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','kör')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_BARD_CANNOT_SEE_OR_ACT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_target_state.conditions)='array'
        THEN v_target_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN ('deafened','sağır')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CANNOT_HEAR';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ))='array' THEN coalesce(
        v_target_state.sheet_snapshot->'conditionImmunities',
        v_target_state.sheet_snapshot->'condition_immunities'
      ) ELSE '[]'::jsonb END
    ) immunity(value)
    WHERE lower(coalesce(immunity.value->>'condition_id',immunity.value->>'conditionId',
      immunity.value->>'name',immunity.value #>> '{}')) IN
      ('charmed','charmed condition','cezbedilmiş','cezbedilme')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_CHARM_IMMUNE';
  END IF;

  SELECT * INTO v_reaction
    FROM gm_combat.combatant_reaction_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR NOT v_reaction.reaction_available THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_UNAVAILABLE';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=v_room.id
   FOR SHARE;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_encounter.encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SCENE_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_member::text)<>1
     OR (SELECT count(*) FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
       WHERE e.value->>'actorId'=v_roll_request.member_id::text)<>1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKENS_REQUIRED';
  END IF;
  SELECT e.value INTO v_bard_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT e.value INTO v_target_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_roll_request.member_id::text;

  IF coalesce(v_bard_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_bard_token->>'y','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TOKEN_GEOMETRY_INVALID';
  END IF;
  v_bard_x:=(v_bard_token->>'x')::integer;
  v_bard_y:=(v_bard_token->>'y')::integer;
  v_target_x:=(v_target_token->>'x')::integer;
  v_target_y:=(v_target_token->>'y')::integer;
  v_bard_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_bard_state.sheet_snapshot);
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(v_target_state.actor_type,v_target_state.sheet_snapshot);
  IF v_bard_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_ACTOR_SIZE_UNKNOWN';
  END IF;
  v_gap_x:=greatest(0,v_bard_x-(v_target_x+v_target_size-1),
    v_target_x-(v_bard_x+v_bard_size-1));
  v_gap_y:=greatest(0,v_bard_y-(v_target_y+v_target_size-1),
    v_target_y-(v_bard_y+v_bard_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_OUT_OF_RANGE';
  END IF;
  v_sight:=gm_scene.line_of_sight_clear_2014(
    v_scene.scene_json,v_bard_x,v_bard_y,v_target_x,v_target_y
  );
  IF NOT coalesce(v_sight,false) THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_TARGET_NOT_VISIBLE';
  END IF;

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_NO_INSPIRATION_USES';
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_bard_level);
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  IF p_roll_kind='ability_check' THEN
    v_new_total:=v_old_total-v_bonus;
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'success',v_new_total>=v_dc,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Yetenek kontrolü %s → %s',
      v_die_faces,v_bonus,v_old_total,v_new_total);
  ELSIF p_roll_kind='attack' THEN
    v_new_total:=v_old_total-v_bonus;
    v_new_hit:=(v_natural<>1 AND (v_natural=20 OR v_new_total>=v_target_ac));
    v_result:=v_result||jsonb_build_object(
      'total',v_new_total,'hit',v_new_hit,
      'damage_total',CASE WHEN v_new_hit THEN coalesce((v_result->>'damage_total')::integer,0) ELSE 0 END,
      'cutting_words_reduction',v_bonus,'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Saldırı toplamı %s → %s · %s',
      v_die_faces,v_bonus,v_old_total,v_new_total,
      CASE WHEN v_new_hit THEN 'İSABET' ELSE 'ISKA' END);
  ELSE
    v_new_damage:=greatest(0,v_old_damage-v_bonus);
    v_result:=v_result||jsonb_build_object(
      'damage_total',v_new_damage,
      'cutting_words_damage_reduction',least(v_bonus,v_old_damage),
      'cutting_words_die_faces',v_die_faces,
      'cutting_words_bard_member_id',v_member
    );
    v_log:=format('Keskin Sözler · d%s [%s] · Hasar %s → %s',
      v_die_faces,v_bonus,v_old_damage,v_new_damage);
  END IF;

  UPDATE gm_s02.roll_requests
     SET rpc_result=v_roll_request.rpc_result||jsonb_build_object('result',v_result)
   WHERE room_id=v_room.id AND member_id=v_roll_request.member_id
     AND permit_id=v_roll_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_roll_request.member_id;

  UPDATE gm_combat.combatant_reaction_states
     SET reaction_available=false,last_spent_at=clock_timestamp(),
         revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND reaction_available=true;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_REACTION_RACE'; END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0
   RETURNING uses_remaining INTO v_uses_remaining;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',v_uses_remaining,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_CUTTING_WORDS_SHEET_SYNC_FAILED'; END IF;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bardic_inspiration}',
       jsonb_build_object('uses_remaining',v_uses_remaining,
         'maximum_uses',v_resource.maximum_uses,'last_use','cutting_words'),
       true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  v_receipt_id:=gen_random_uuid();
  INSERT INTO gm_s02.bard_cutting_words_receipts_2014(
    id,room_id,bard_member_id,target_member_id,request_id,roll_receipt_id,
    roll_kind,die_faces,reduction,result
  ) VALUES (
    v_receipt_id,v_room.id,v_member,v_roll_request.member_id,p_request_id,
    p_roll_receipt_id,p_roll_kind,v_die_faces,v_bonus,
    jsonb_build_object('status','committed','roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'total',v_result->>'total',
      'damage_total',v_result->>'damage_total','hit',v_result->>'hit',
      'distance_feet',v_distance_ft)
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_receipt_id,
    'result',jsonb_build_object('roll_receipt_id',p_roll_receipt_id,
      'roll_kind',p_roll_kind,'die_faces',v_die_faces,'reduction',v_bonus,
      'uses_remaining',v_uses_remaining,'distance_feet',v_distance_ft,
      'hit',v_result->>'hit','damage_total',v_result->>'damage_total'));
END;
$fn$;

ALTER FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_cutting_words_v1(text,text,uuid,text,uuid)
  IS 'D&D 5e 2014 College of Lore: reaction + Bardic Inspiration die to reduce an attack, damage or ability-check roll for a visible hearing creature within 60 feet before GM/Combat Owner resolution.';

NOTIFY pgrst,'reload schema';
COMMIT;
