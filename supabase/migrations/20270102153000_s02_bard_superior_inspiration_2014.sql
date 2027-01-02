-- D&D 5e 2014 Bard: Superior Inspiration (Üstün Esin), level 20.
-- Recover one Bardic Inspiration use when the Bard rolls initiative with zero
-- remaining uses. Resource, sheet mirror and receipt are one transaction.
BEGIN;

CREATE TABLE gm_s02.bard_superior_inspiration_receipts_2014 (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  permit_id uuid NOT NULL REFERENCES gm_s02.permits(id) ON DELETE RESTRICT,
  roll_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  recovered_uses integer NOT NULL CHECK (recovered_uses=1),
  result jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (room_id,member_id,roll_receipt_id),
  UNIQUE (permit_id)
);
ALTER TABLE gm_s02.bard_superior_inspiration_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.bard_superior_inspiration_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.bard_superior_inspiration_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.bard_superior_inspiration_recover_2014(
  p_room_id uuid,
  p_member_id uuid,
  p_permit_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_roll gm_s02.roll_requests%ROWTYPE;
  v_receipt gm_s02.receipts%ROWTYPE;
  v_existing gm_s02.bard_superior_inspiration_receipts_2014%ROWTYPE;
  v_result jsonb;
  v_level integer;
  v_die_faces integer;
  v_superior_receipt_id uuid;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_room_id IS NULL OR p_member_id IS NULL OR p_permit_id IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_SUPERIOR_INSPIRATION_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_roll
    FROM gm_s02.roll_requests
   WHERE room_id=p_room_id AND member_id=p_member_id
     AND permit_id=p_permit_id AND request_kind='initiative'
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_SUPERIOR_INSPIRATION_INITIATIVE_REQUIRED'; END IF;

  SELECT * INTO v_receipt
    FROM gm_s02.receipts
   WHERE room_id=p_room_id AND member_id=p_member_id
     AND permit_id=p_permit_id AND consumed_at IS NOT NULL
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_SUPERIOR_INSPIRATION_ROLL_RECEIPT_REQUIRED'; END IF;

  SELECT * INTO v_existing
    FROM gm_s02.bard_superior_inspiration_receipts_2014
   WHERE room_id=p_room_id AND member_id=p_member_id
     AND roll_receipt_id=v_receipt.id
   FOR UPDATE;
  IF FOUND THEN
    RETURN jsonb_build_object('status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result,'idempotent_replay',true);
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM gm_s02.uid()
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_APPROVED_SHEET_REQUIRED';
  END IF;

  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('bard','ozan','buyucu ozan')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','not_applicable','reason','not_a_bard');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level<20 THEN
    RETURN jsonb_build_object('status','not_applicable','reason','level_below_20');
  END IF;
  v_die_faces:=gm_s02.bardic_inspiration_die_faces_2014(v_level);

  SELECT * INTO v_resource
    FROM gm_s02.class_feature_resources
   WHERE room_id=p_room_id AND member_id=p_member_id
     AND feature_key='bardic_inspiration'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.maximum_uses<1 THEN
    RETURN jsonb_build_object('status','not_applicable','reason','resource_not_initialized');
  END IF;
  IF v_resource.uses_remaining>0 THEN
    RETURN jsonb_build_object('status','not_needed','uses_remaining',v_resource.uses_remaining);
  END IF;
  -- Keep the already validated resource maximum, but rebind it to the latest
  -- GM-approved sheet revision before restoring exactly one use.
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=1,source_revision=v_binding.revision,
         updated_at=clock_timestamp()
   WHERE room_id=p_room_id AND member_id=p_member_id
     AND feature_key='bardic_inspiration' AND uses_remaining=0;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_SUPERIOR_INSPIRATION_RECOVERY_RACE'; END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{classResources}',
       coalesce(character->'classResources','{}'::jsonb)||jsonb_build_object(
         'bard.bardic_inspiration',
         jsonb_build_object('max',v_resource.maximum_uses,'current',1,
           'recharge',v_resource.reset_kind)
       ),true
     )
   WHERE id=p_member_id AND room_id=p_room_id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_SUPERIOR_INSPIRATION_SHEET_SYNC_FAILED'; END IF;

  v_result:=jsonb_build_object(
    'feature_key','bard_superior_inspiration',
    'feature_name','Üstün Esin',
    'bard_level',v_level,
    'recovered_uses',1,
    'uses_remaining',1,
    'maximum_uses',v_resource.maximum_uses,
    'die_faces',v_die_faces,
    'initiative_receipt_id',v_receipt.id
  );
  INSERT INTO gm_s02.bard_superior_inspiration_receipts_2014(
    room_id,member_id,permit_id,roll_receipt_id,recovered_uses,result
  ) VALUES (
    p_room_id,p_member_id,p_permit_id,v_receipt.id,1,v_result
  ) RETURNING id INTO v_superior_receipt_id;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  SELECT p_room_id,room.turn_no,p_member_id,'roll',
    'Üstün Esin · Ozan İlhamı kullanımın 1 olarak yenilendi.','party'
  FROM public.dnd_rooms room WHERE room.id=p_room_id;

  RETURN jsonb_build_object('status','recovered','receipt_id',v_superior_receipt_id,'result',v_result);
END;
$fn$;
ALTER FUNCTION gm_s02.bard_superior_inspiration_recover_2014(uuid,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.bard_superior_inspiration_recover_2014(uuid,uuid,uuid)
  FROM PUBLIC,anon,authenticated,service_role;

DO $patch_bard_superior_inspiration$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_roll_gm_request(text,text,text,text,integer)'::regprocedure
  );

  v_old:=E') values (\n'
    ||E'    v_room.id,v_member,v_gm_message.id,p_request_kind,v_marker_index,v_permit_id,v_output\n'
    ||E'  );';
  v_new:=v_old||E'\n  IF p_request_kind=''initiative'' THEN\n'
    ||E'    v_superior_result:=gm_s02.bard_superior_inspiration_recover_2014(v_room.id,v_member,v_permit_id);\n'
    ||E'    IF v_superior_result->>''status''=''recovered'' THEN\n'
    ||E'      v_result:=v_result||jsonb_build_object(''superior_inspiration_recovered'',true);\n'
    ||E'      v_output:=v_output||jsonb_build_object(''result'',v_result,''superior_inspiration'',v_superior_result);\n'
    ||E'      UPDATE gm_s02.roll_requests SET rpc_result=v_output\n'
    ||E'       WHERE room_id=v_room.id AND member_id=v_member AND permit_id=v_permit_id;\n'
    ||E'    END IF;\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_SUPERIOR_INSPIRATION_INITIATIVE_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  v_ability text;';
  v_new:=v_old||E'\n  v_superior_result jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_SUPERIOR_INSPIRATION_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END
$patch_bard_superior_inspiration$;

NOTIFY pgrst,'reload schema';
COMMIT;
