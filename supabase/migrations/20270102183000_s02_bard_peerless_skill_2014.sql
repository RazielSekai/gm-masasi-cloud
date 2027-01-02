-- D&D 5e 2014 College of Lore: Peerless Skill (Emsalsiz Beceri), level 14.
-- The Lore Bard adds a Bardic Inspiration die to their own pending ability
-- check, after rolling but before the GM has resolved success or failure.
BEGIN;

CREATE TABLE gm_s02.bard_peerless_skill_receipts_2014 (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  request_id uuid NOT NULL,
  die_faces integer NOT NULL CHECK (die_faces IN (6,8,10,12)),
  bonus integer NOT NULL CHECK (bonus BETWEEN 1 AND 12),
  result jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (room_id,member_id,request_id),
  UNIQUE (room_id,member_id,roll_receipt_id)
);
ALTER TABLE gm_s02.bard_peerless_skill_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.bard_peerless_skill_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.bard_peerless_skill_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_bard_peerless_skill_v1(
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
  v_binding gm_s02.bindings%ROWTYPE;
  v_request gm_s02.roll_requests%ROWTYPE;
  v_roll_receipt gm_s02.receipts%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_existing gm_s02.bard_peerless_skill_receipts_2014%ROWTYPE;
  v_character jsonb;
  v_result jsonb;
  v_output jsonb;
  v_result_record jsonb;
  v_level integer;
  v_cha integer;
  v_max_uses integer;
  v_uses_remaining integer;
  v_die_faces integer;
  v_bonus integer;
  v_old_total integer;
  v_new_total integer;
  v_dc integer;
  v_success boolean;
  v_reset_kind text;
  v_log text;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_roll_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_PEERLESS_SKILL_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_existing
    FROM gm_s02.bard_peerless_skill_receipts_2014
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
    RAISE EXCEPTION 'S02_BARD_PEERLESS_SKILL_PENDING_ABILITY_CHECK_REQUIRED';
  END IF;

  SELECT * INTO v_roll_receipt
    FROM gm_s02.receipts
   WHERE id=p_roll_receipt_id AND room_id=v_room.id
     AND member_id=v_member AND permit_id=v_request.permit_id
   FOR UPDATE;
  IF NOT FOUND OR v_roll_receipt.consumed_at IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_PEERLESS_SKILL_ROLL_RECEIPT_REQUIRED';
  END IF;

  SELECT * INTO v_existing
    FROM gm_s02.bard_peerless_skill_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member
     AND roll_receipt_id=p_roll_receipt_id
   FOR UPDATE;
  IF FOUND THEN RAISE EXCEPTION 'S02_BARD_PEERLESS_SKILL_ALREADY_USED'; END IF;

  v_result:=v_request.rpc_result->'result';
  IF position('yetenek kontrolü' IN lower(coalesce(v_result->>'roll_message','')))=0
     OR coalesce(v_result->>'total','') !~ '^-?[0-9]{1,5}$'
     OR coalesce(v_result->>'dc','') !~ '^[0-9]{1,2}$'
     OR coalesce(v_result->>'ability','') NOT IN ('str','dex','con','int','wis','cha') THEN
    RAISE EXCEPTION 'S02_BARD_PEERLESS_SKILL_ABILITY_CHECK_ONLY';
  END IF;
  IF v_result ? 'bardic_inspiration_bonus'
     OR v_result ? 'peerless_skill_bonus'
     OR v_result ? 'cutting_words_reduction' THEN
    RAISE EXCEPTION 'S02_BARD_PEERLESS_SKILL_ROLL_ALREADY_MODIFIED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.dnd_rooms room
    CROSS JOIN LATERAL jsonb_array_elements(
      CASE WHEN jsonb_typeof(room.gm_memory->'decisions')='array'
        THEN room.gm_memory->'decisions' ELSE '[]'::jsonb END
    ) decision(value)
    WHERE room.id=v_room.id
      AND decision.value->>'kind'='s02_roll_resolution'
      AND decision.value->>'receipt_id'=p_roll_receipt_id::text
  ) THEN
    RAISE EXCEPTION 'S02_BARD_PEERLESS_SKILL_GM_ALREADY_RESOLVED';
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
  v_character:=v_binding.approved_sheet;

  IF lower(translate(coalesce(v_character->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('bard','ozan','buyucu ozan')
     OR coalesce(v_character->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_BARD_PEERLESS_SKILL_BARD_REQUIRED';
  END IF;
  v_level:=(v_character->>'level')::integer;
  IF v_level<14
     OR lower(translate(coalesce(
       v_character->>'subclass',v_character->>'subclassName',v_character->>'subclassId',''
     ),'çğıöşü','cgiosu')) NOT IN ('bilgi koleji','bilgi','lore','college of lore') THEN
    RAISE EXCEPTION 'S02_BARD_PEERLESS_SKILL_LORE_LEVEL_FOURTEEN_REQUIRED';
  END IF;

  IF coalesce(v_character->'abilityScores'->>'cha','') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_BARD_PEERLESS_SKILL_CHARISMA_INVALID';
  END IF;
  v_cha:=(v_character->'abilityScores'->>'cha')::integer;
  v_max_uses:=gm_s02.bardic_inspiration_uses_2014(v_cha);
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_level);
  v_reset_kind:=CASE WHEN v_level>=5 THEN 'short_or_long_rest' ELSE 'long_rest' END;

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
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.uses_remaining<1 THEN
    RAISE EXCEPTION 'S02_BARD_PEERLESS_SKILL_NO_INSPIRATION_USES';
  END IF;

  v_old_total:=(v_result->>'total')::integer;
  v_dc:=(v_result->>'dc')::integer;
  v_bonus:=1+floor(random()*v_die_faces)::integer;
  v_new_total:=v_old_total+v_bonus;
  v_success:=v_new_total>=v_dc;
  v_uses_remaining:=v_resource.uses_remaining-1;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_uses_remaining,source_revision=v_binding.revision,
         updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='bardic_inspiration' AND uses_remaining>0;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_PEERLESS_SKILL_RESOURCE_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,
           'current',v_uses_remaining,'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_PEERLESS_SKILL_SHEET_SYNC_FAILED'; END IF;

  v_result:=v_result||jsonb_build_object(
    'total',v_new_total,
    'success',v_success,
    'peerless_skill_bonus',v_bonus,
    'peerless_skill_die_faces',v_die_faces,
    'peerless_skill_feature','bilgi_koleji_emsalsiz_beceri'
  );
  v_log:=format('Emsalsiz Beceri · d%s [%s] · Yetenek kontrolü %s → %s',
    v_die_faces,v_bonus,v_old_total,v_new_total);
  v_result:=v_result||jsonb_build_object(
    'roll_message',coalesce(v_result->>'roll_message','')||' · '||v_log
  );

  v_output:=v_request.rpc_result||jsonb_build_object(
    'result',v_result,
    'peerless_skill',jsonb_build_object(
      'status','committed','bonus',v_bonus,'die_faces',v_die_faces,
      'uses_remaining',v_uses_remaining
    )
  );
  UPDATE gm_s02.roll_requests
     SET rpc_result=v_output
   WHERE room_id=v_room.id AND member_id=v_member AND permit_id=v_request.permit_id;
  UPDATE gm_s02.receipts
     SET result=v_result
   WHERE id=v_roll_receipt.id AND room_id=v_room.id AND member_id=v_member;

  v_result_record:=jsonb_build_object(
    'feature_key','bard_peerless_skill','feature_name','Emsalsiz Beceri',
    'bard_level',v_level,'roll_receipt_id',p_roll_receipt_id,
    'bonus',v_bonus,'die_faces',v_die_faces,'old_total',v_old_total,
    'new_total',v_new_total,'success',v_success,'uses_remaining',v_uses_remaining
  );
  INSERT INTO gm_s02.bard_peerless_skill_receipts_2014(
    room_id,member_id,roll_receipt_id,request_id,die_faces,bonus,result
  ) VALUES (
    v_room.id,v_member,p_roll_receipt_id,p_request_id,v_die_faces,v_bonus,v_result_record
  );

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_log,'party');

  RETURN jsonb_build_object(
    'status','committed','receipt_id',v_roll_receipt.id,
    'result',v_result_record,'idempotent_replay',false
  );
END;
$fn$;

ALTER FUNCTION public.s02_bard_peerless_skill_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_peerless_skill_v1(text,text,uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_peerless_skill_v1(text,text,uuid,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_peerless_skill_v1(text,text,uuid,uuid)
  IS 'D&D 5e 2014 College of Lore Peerless Skill: expend one Bardic Inspiration to add its die to the Lore Bard own pending ability check before GM resolution.';
NOTIFY pgrst,'reload schema';
COMMIT;
