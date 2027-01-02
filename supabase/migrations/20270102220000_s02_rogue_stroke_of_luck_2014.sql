-- D&D 5e 2014 Rogue Stroke of Luck.
-- One use per long rest: change a missed attack against a target into a hit,
-- or change a failed ability check into a success. It never changes saves.
BEGIN;

-- Preserve every currently registered feature key, including Bardic Inspiration.
ALTER TABLE gm_s02.class_feature_resources
  DROP CONSTRAINT IF EXISTS class_feature_resources_feature_key_check;
ALTER TABLE gm_s02.class_feature_resources
  ADD CONSTRAINT class_feature_resources_feature_key_check
  CHECK (feature_key IN (
    'second_wind','barbarian_rage','monk_ki','bardic_inspiration',
    'rogue_stroke_of_luck'
  ));

CREATE TABLE IF NOT EXISTS gm_s02.rogue_stroke_of_luck_decisions_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_receipt gm_s02.receipts%ROWTYPE;
  v_request_digest text;
  v_operation text;
  v_result jsonb;
  v_existing gm_s02.rogue_stroke_of_luck_decisions_2014%ROWTYPE;
  v_request gm_s02.roll_requests%ROWTYPE;
  v_damage_formula text;
  v_formula_match text[];
  v_dice_count integer;
  v_dice_sides integer;
  v_die integer;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_sum integer:=0;
  v_damage_flat integer:=0;
  v_sneak_count integer:=0;
  v_sneak_dice jsonb:='[]'::jsonb;
  v_sneak_sum integer:=0;
  v_natural integer;
  v_modifier integer;
  v_attack_damage integer:=0;
  v_turn_id uuid;
  v_new_result jsonb;
  v_encounter_id uuid;
  v_level integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR auth.uid() IS NULL THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_receipt_id IS NULL
     OR p_decision NOT IN ('attack_hit','ability_success') THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_INPUT_INVALID';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_s02:rogue-stroke-of-luck:'||v_room.id::text||':'||v_member::text,0));

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM auth.uid()
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_APPROVED_SHEET_REQUIRED');
  END IF;
  IF translate(lower(coalesce(v_binding.approved_sheet->>'class',
      v_binding.approved_sheet->>'className','')),'çğıöşü','cgiosu') NOT IN ('rogue','duzenbaz')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$'
     OR (v_binding.approved_sheet->>'level')::integer<>20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_LEVEL_20_REQUIRED');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;

  SELECT * INTO v_receipt FROM gm_s02.receipts
   WHERE id=p_receipt_id AND room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.expires_at<=clock_timestamp() THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_RECEIPT_NOT_FOUND');
  END IF;

  v_encounter_id:=nullif(v_receipt.result->>'encounter_id','')::uuid;
  v_operation:=CASE v_receipt.result->>'roll_kind'
    WHEN 'weapon_attack' THEN 'attack'
    WHEN 'ability_check' THEN 'ability_check'
    ELSE 'unsupported' END;

  IF p_decision='attack_hit' THEN
    IF v_operation<>'attack'
       OR v_receipt.result->>'roll_kind'<>'weapon_attack'
       OR coalesce((v_receipt.result->>'hit')::boolean,true)
       OR coalesce((v_receipt.result->>'natural_1')::boolean,false)
       OR v_receipt.result->>'target_actor_id' IS NULL THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_REQUIRES_MISSED_WEAPON_ATTACK');
    END IF;
    IF v_receipt.v5_combat_applied_at IS NOT NULL THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_ATTACK_ALREADY_APPLIED');
    END IF;
    v_damage_formula:=coalesce(v_receipt.result->>'damage_dice_formula','');
    v_damage_flat:=coalesce(nullif(v_receipt.result->>'damage_flat_bonus','')::integer,0);
    v_formula_match:=regexp_match(v_damage_formula,'^([0-9]{1,2})d([0-9]{1,2})
  ELSE
    IF v_operation<>'ability_check'
       OR v_receipt.result->>'save_kind'<>'kontrol'
       OR coalesce((v_receipt.result->>'success')::boolean,true)
       OR coalesce(v_receipt.result->>'skill','')='' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_REQUIRES_FAILED_ABILITY_CHECK');
    END IF;
    v_new_result:=v_receipt.result||jsonb_build_object(
      'success',true,'stroke_of_luck_applied',true,
      'stroke_of_luck_original_success',false,
      'stroke_of_luck_decision','ability_success'
    );
  END IF;

  IF v_encounter_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM gm_combat.encounters e
     WHERE e.room_id=v_room.id AND e.encounter_id=v_encounter_id AND e.status='active'
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;

  v_request_digest:='sha256:'||encode(sha256(convert_to(
    p_receipt_id::text||':'||p_decision,'UTF8')),'hex');

  SELECT * INTO v_existing FROM gm_s02.rogue_stroke_of_luck_decisions_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>v_request_digest
       OR v_existing.receipt_id<>p_receipt_id THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_ROGUE_STROKE_OF_LUCK_REQUEST_ID_REUSED');
    END IF;
    RETURN v_existing.result||jsonb_build_object('status','duplicate','idempotent_replay',true);
  END IF;
  IF EXISTS (
    SELECT 1 FROM gm_s02.rogue_stroke_of_luck_decisions_2014
     WHERE room_id=v_room.id AND member_id=v_member AND receipt_id=p_receipt_id
  ) THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_ROGUE_STROKE_OF_LUCK_RECEIPT_ALREADY_DECIDED');
  END IF;
  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='rogue_stroke_of_luck' FOR UPDATE;
  IF NOT FOUND THEN
    INSERT INTO gm_s02.class_feature_resources(
      room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
    ) VALUES(v_room.id,v_member,'rogue_stroke_of_luck',1,1,'long_rest',v_binding.revision)
    ON CONFLICT(room_id,member_id,feature_key) DO NOTHING;
    SELECT * INTO v_resource FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member
       AND feature_key='rogue_stroke_of_luck' FOR UPDATE;
  END IF;
  IF v_resource.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_ROGUE_STROKE_OF_LUCK_RESOURCE_REVISION_MISMATCH');
  END IF;
  IF v_resource.last_rest_request_id IS DISTINCT FROM 'initial' AND v_resource.source_revision=v_binding.revision THEN
    NULL;
  END IF;
  IF v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_NO_USES_REMAINING');
  END IF;

  -- Re-read the receipt after the resource row lock to serialize against a concurrent retry.
  SELECT * INTO v_receipt FROM gm_s02.receipts
   WHERE id=p_receipt_id AND room_id=v_room.id AND member_id=v_member FOR UPDATE;

  IF p_decision='attack_hit' THEN
    SELECT * INTO v_request FROM gm_s02.roll_requests
     WHERE room_id=v_room.id AND member_id=v_member
       AND permit_id=v_receipt.permit_id AND request_kind='attack'
     FOR UPDATE;
    IF NOT FOUND OR v_request.rpc_result->>'receipt_id'<>v_receipt.id::text
       OR v_request.rpc_result->'result' IS DISTINCT FROM v_receipt.result THEN
      RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_ATTACK_REQUEST_RECEIPT_MISMATCH';
    END IF;
    UPDATE gm_s02.receipts SET result=v_new_result
     WHERE id=v_receipt.id;
    UPDATE gm_s02.roll_requests SET rpc_result=
      jsonb_set(v_request.rpc_result,'{result}',v_new_result,true)
     WHERE room_id=v_room.id AND member_id=v_member
       AND permit_id=v_receipt.permit_id AND request_kind='attack';
  ELSE
    UPDATE gm_s02.receipts SET result=v_new_result
     WHERE id=v_receipt.id;
    SELECT * INTO v_request FROM gm_s02.roll_requests
     WHERE room_id=v_room.id AND member_id=v_member
       AND permit_id=v_receipt.permit_id
     FOR UPDATE;
    IF FOUND THEN
      UPDATE gm_s02.roll_requests SET rpc_result=
        jsonb_set(v_request.rpc_result,'{result}',v_new_result,true)
       WHERE room_id=v_room.id AND member_id=v_member AND permit_id=v_receipt.permit_id;
    END IF;
  END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,
         updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='rogue_stroke_of_luck' AND uses_remaining>0
   RETURNING * INTO v_resource;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_ATOMIC_RESOURCE_SPEND_FAILED';
  END IF;

  INSERT INTO gm_s02.rogue_stroke_of_luck_decisions_2014(
    room_id,member_id,request_id,request_digest,receipt_id,result
  ) VALUES (
    v_room.id,v_member,p_request_id,v_request_digest,p_receipt_id,
    jsonb_build_object('status','used','feature_key','rogue_stroke_of_luck',
      'decision',p_decision,'receipt_id',p_receipt_id,
      'result',v_new_result,'uses_remaining',v_resource.uses_remaining,
      'reset_kind','long_rest','idempotent_replay',false)
  );
  v_result:=jsonb_build_object(
    'status','used','feature_key','rogue_stroke_of_luck',
    'decision',p_decision,'receipt_id',p_receipt_id,
    'result',v_new_result,
    'uses_remaining',v_resource.uses_remaining,
    'reset_kind','long_rest','idempotent_replay',false
  );
  RETURN v_result;
END;
$fn$;

-- Extend the existing S-02 rest owner so a long rest refreshes Stroke of Luck.
DO $patch_rogue_stroke_of_luck_rest_2014$
DECLARE
  v_definition text;
  v_anchor text;
  v_patch text;
BEGIN
  v_definition:=pg_get_functiondef('public.s02_apply_class_feature_rest_v1(text,text,text)'::regprocedure);
  v_anchor:=E'  IF v_class NOT IN (''fighter'',''savasci'') THEN\n'
    ||E'    RETURN v_rest_result;\n'
    ||E'  END IF;\n';
  IF position(v_anchor IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_REST_OWNER_ANCHOR_MISSING';
  END IF;
  v_patch:=E'  IF v_class IN (''rogue'',''duzenbaz'') THEN\n'
    ||E'    IF v_request_data->>''kind''<>''long'' THEN\n'
    ||E'      RETURN v_rest_result||jsonb_build_object(''feature_key'',''rogue_stroke_of_luck'',\n'
    ||E'        ''resource_status'',''ignored'',''reset_kind'',''long_rest'');\n'
    ||E'    END IF;\n'
    ||E'    IF v_level<>20 THEN\n'
    ||E'      RETURN v_rest_result||jsonb_build_object(''feature_key'',''rogue_stroke_of_luck'',\n'
    ||E'        ''resource_status'',''ignored'',''reset_kind'',''long_rest'');\n'
    ||E'    END IF;\n'
    ||E'    INSERT INTO gm_s02.class_feature_resources(\n'
    ||E'      room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,\n'
    ||E'      source_revision,last_rest_request_id\n'
    ||E'    ) VALUES(v_room.id,v_member,''rogue_stroke_of_luck'',1,1,''long_rest'',\n'
    ||E'      v_binding.revision,p_request_id)\n'
    ||E'    ON CONFLICT(room_id,member_id,feature_key) DO UPDATE\n'
    ||E'      SET maximum_uses=1,uses_remaining=1,reset_kind=''long_rest'',\n'
    ||E'          source_revision=EXCLUDED.source_revision,\n'
    ||E'          last_rest_request_id=EXCLUDED.last_rest_request_id,updated_at=clock_timestamp()\n'
    ||E'      WHERE gm_s02.class_feature_resources.last_rest_request_id\n'
    ||E'            IS DISTINCT FROM EXCLUDED.last_rest_request_id;\n'
    ||E'    UPDATE public.dnd_players player SET character=jsonb_set(\n'
    ||E'      coalesce(player.character,''{}''::jsonb),''{classResources}'',\n'
    ||E'      coalesce(player.character->''classResources'',''{}''::jsonb)||jsonb_build_object(\n'
    ||E'        ''rogue.stroke_of_luck'',jsonb_build_object(''max'',1,''current'',1,''recharge'',''long_rest'')),true)\n'
    ||E'     WHERE player.id=v_member AND player.room_id=v_room.id AND player.role=''player'';\n'
    ||E'    UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(\n'
    ||E'      coalesce(approved_sheet,''{}''::jsonb),''{classResources}'',\n'
    ||E'      coalesce(approved_sheet->''classResources'',''{}''::jsonb)||jsonb_build_object(\n'
    ||E'        ''rogue.stroke_of_luck'',jsonb_build_object(''max'',1,''current'',1,''recharge'',''long_rest'')),true)\n'
    ||E'     WHERE room_id=v_room.id AND member_id=v_member AND user_id=v_user AND approved_revision=revision;\n'
    ||E'    RETURN v_rest_result||jsonb_build_object(''feature_key'',''rogue_stroke_of_luck'',\n'
    ||E'      ''maximum_uses'',1,''uses_remaining'',1,''reset_kind'',''long_rest'');\n'
    ||E'  END IF;\n\n';
  v_definition:=replace(v_definition,v_anchor,v_patch||v_anchor);
  EXECUTE v_definition;
END;
$patch_rogue_stroke_of_luck_rest_2014$;

ALTER FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_apply_class_feature_rest_v1(text,text,text) TO authenticated;

ALTER FUNCTION public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text)
  TO authenticated;

COMMIT;
),
  receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id),
  UNIQUE(room_id,member_id,receipt_id)
);
ALTER TABLE gm_s02.rogue_stroke_of_luck_decisions_2014 OWNER TO postgres;
ALTER TABLE gm_s02.rogue_stroke_of_luck_decisions_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.rogue_stroke_of_luck_decisions_2014 FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_rogue_stroke_of_luck_2014(
  p_code text,
  p_invite text,
  p_request_id uuid,
  p_receipt_id uuid,
  p_decision text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_receipt gm_s02.receipts%ROWTYPE;
  v_request_digest text;
  v_operation text;
  v_result jsonb;
  v_new_result jsonb;
  v_encounter_id uuid;
  v_level integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR auth.uid() IS NULL THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_receipt_id IS NULL
     OR p_decision NOT IN ('attack_hit','ability_success') THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_INPUT_INVALID';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_s02:rogue-stroke-of-luck:'||v_room.id::text||':'||v_member::text,0));

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM auth.uid()
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_APPROVED_SHEET_REQUIRED');
  END IF;
  IF translate(lower(coalesce(v_binding.approved_sheet->>'class',
      v_binding.approved_sheet->>'className','')),'çğıöşü','cgiosu') NOT IN ('rogue','duzenbaz')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$'
     OR (v_binding.approved_sheet->>'level')::integer<>20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_LEVEL_20_REQUIRED');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;

  SELECT * INTO v_receipt FROM gm_s02.receipts
   WHERE id=p_receipt_id AND room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.expires_at<=clock_timestamp() THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_RECEIPT_NOT_FOUND');
  END IF;

  v_encounter_id:=nullif(v_receipt.result->>'encounter_id','')::uuid;
  v_operation:=CASE v_receipt.result->>'roll_kind'
    WHEN 'weapon_attack' THEN 'attack'
    WHEN 'ability_check' THEN 'ability_check'
    ELSE 'unsupported' END;

  IF p_decision='attack_hit' THEN
    IF v_operation<>'attack'
       OR v_receipt.result->>'roll_kind'<>'weapon_attack'
       OR coalesce((v_receipt.result->>'hit')::boolean,true)
       OR coalesce((v_receipt.result->>'natural_1')::boolean,false)
       OR v_receipt.result->>'target_actor_id' IS NULL THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_REQUIRES_MISSED_WEAPON_ATTACK');
    END IF;
    IF v_receipt.v5_combat_applied_at IS NOT NULL THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_ATTACK_ALREADY_APPLIED');
    END IF;
  ELSE
    IF v_operation<>'ability_check'
       OR coalesce((v_receipt.result->>'success')::boolean,true)
       OR coalesce(v_receipt.result->>'skill','')='' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_REQUIRES_FAILED_ABILITY_CHECK');
    END IF;
  END IF;

  IF v_encounter_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM gm_combat.encounters e
     WHERE e.room_id=v_room.id AND e.encounter_id=v_encounter_id AND e.status='active'
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;

  v_request_digest:='sha256:'||encode(sha256(convert_to(
    p_receipt_id::text||':'||p_decision,'UTF8')),'hex');
  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='rogue_stroke_of_luck' FOR UPDATE;
  IF NOT FOUND THEN
    INSERT INTO gm_s02.class_feature_resources(
      room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
    ) VALUES(v_room.id,v_member,'rogue_stroke_of_luck',1,1,'long_rest',v_binding.revision)
    ON CONFLICT(room_id,member_id,feature_key) DO NOTHING;
    SELECT * INTO v_resource FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member
       AND feature_key='rogue_stroke_of_luck' FOR UPDATE;
  END IF;
  IF v_resource.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_ROGUE_STROKE_OF_LUCK_RESOURCE_REVISION_MISMATCH');
  END IF;
  IF v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_NO_USES_REMAINING');
  END IF;

  -- Re-read the receipt after the resource row lock to serialize against a concurrent retry.
  SELECT * INTO v_receipt FROM gm_s02.receipts
   WHERE id=p_receipt_id AND room_id=v_room.id AND member_id=v_member FOR UPDATE;

  IF p_decision='attack_hit' THEN
    v_new_result:=v_receipt.result||jsonb_build_object(
      'hit',true,'stroke_of_luck_applied',true,
      'stroke_of_luck_original_hit',false,
      'stroke_of_luck_decision','attack_hit'
    );
    UPDATE gm_s02.receipts SET result=v_new_result
     WHERE id=v_receipt.id;
  ELSE
    v_new_result:=v_receipt.result||jsonb_build_object(
      'success',true,'stroke_of_luck_applied',true,
      'stroke_of_luck_original_success',false,
      'stroke_of_luck_decision','ability_success'
    );
    UPDATE gm_s02.receipts SET result=v_new_result
     WHERE id=v_receipt.id;
  END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,
         updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='rogue_stroke_of_luck' AND uses_remaining>0
   RETURNING * INTO v_resource;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_ATOMIC_RESOURCE_SPEND_FAILED';
  END IF;

  v_result:=jsonb_build_object(
    'status','used','feature_key','rogue_stroke_of_luck',
    'decision',p_decision,'receipt_id',p_receipt_id,
    'result',v_new_result,
    'uses_remaining',v_resource.uses_remaining,
    'reset_kind','long_rest','idempotent_replay',false
  );
  RETURN v_result;
END;
$fn$;

ALTER FUNCTION public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text)
  TO authenticated;

COMMIT;
);
    IF v_formula_match IS NOT NULL THEN
      v_dice_count:=(v_formula_match[1])::integer;
      v_dice_sides:=(v_formula_match[2])::integer;
      IF v_dice_count NOT BETWEEN 1 AND 20 OR v_dice_sides NOT IN (4,6,8,10,12,20) THEN
        RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_DAMAGE_FORMULA_UNSUPPORTED');
      END IF;
      FOR v_i IN 1..v_dice_count LOOP
        v_die:=1+floor(random()*v_dice_sides)::integer;
        v_damage_dice:=v_damage_dice||jsonb_build_array(v_die);
        v_damage_sum:=v_damage_sum+v_die;
      END LOOP;
    ELSIF v_damage_formula IN ('1+STR','1+DEX') THEN
      v_damage_sum:=1;
    ELSE
      RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_DAMAGE_FORMULA_UNSUPPORTED');
    END IF;

    -- Sneak Attack is rolled now too when the original approved attack receipt
    -- had qualified and the player selected it.
    IF coalesce((v_receipt.result->>'sneak_attack_eligible')::boolean,false)
       AND coalesce((v_receipt.result->>'sneak_attack_selected')::boolean,false)
       AND NOT coalesce((v_receipt.result->>'sneak_attack_deferred')::boolean,false) THEN
      SELECT * INTO v_binding FROM gm_s02.bindings
       WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
      v_sneak_count:=ceil(((v_binding.approved_sheet->>'level')::integer)::numeric/2)::integer;
      FOR v_i IN 1..v_sneak_count LOOP
        v_die:=1+floor(random()*6)::integer;
        v_sneak_dice:=v_sneak_dice||jsonb_build_array(v_die);
        v_sneak_sum:=v_sneak_sum+v_die;
      END LOOP;
    END IF;
    v_attack_damage:=greatest(0,v_damage_sum+v_damage_flat+v_sneak_sum);
    v_new_result:=v_receipt.result||jsonb_build_object(
      'hit',true,'damage_dice',v_damage_dice,
      'damage_dice_total',v_damage_sum,
      'damage_total',v_attack_damage,
      'sneak_attack_applied',v_sneak_count>0,
      'sneak_attack_dice',v_sneak_dice,
      'sneak_attack_dice_total',v_sneak_sum,
      'sneak_attack_dice_count',v_sneak_count,
      'stroke_of_luck_applied',true,
      'stroke_of_luck_original_hit',false,
      'stroke_of_luck_decision','attack_hit'
    );
  ELSE
    IF v_operation<>'ability_check'
       OR coalesce((v_receipt.result->>'success')::boolean,true)
       OR coalesce(v_receipt.result->>'skill','')='' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_REQUIRES_FAILED_ABILITY_CHECK');
    END IF;
  END IF;

  IF v_encounter_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM gm_combat.encounters e
     WHERE e.room_id=v_room.id AND e.encounter_id=v_encounter_id AND e.status='active'
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;

  v_request_digest:='sha256:'||encode(sha256(convert_to(
    p_receipt_id::text||':'||p_decision,'UTF8')),'hex');

  SELECT * INTO v_existing FROM gm_s02.rogue_stroke_of_luck_decisions_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>v_request_digest
       OR v_existing.receipt_id<>p_receipt_id THEN
      RETURN jsonb_build_object('status','conflict','error_code','S02_ROGUE_STROKE_OF_LUCK_REQUEST_ID_REUSED');
    END IF;
    RETURN v_existing.result||jsonb_build_object('status','duplicate','idempotent_replay',true);
  END IF;
  IF EXISTS (
    SELECT 1 FROM gm_s02.rogue_stroke_of_luck_decisions_2014
     WHERE room_id=v_room.id AND member_id=v_member AND receipt_id=p_receipt_id
  ) THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_ROGUE_STROKE_OF_LUCK_RECEIPT_ALREADY_DECIDED');
  END IF;
  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='rogue_stroke_of_luck' FOR UPDATE;
  IF NOT FOUND THEN
    INSERT INTO gm_s02.class_feature_resources(
      room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
    ) VALUES(v_room.id,v_member,'rogue_stroke_of_luck',1,1,'long_rest',v_binding.revision)
    ON CONFLICT(room_id,member_id,feature_key) DO NOTHING;
    SELECT * INTO v_resource FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member
       AND feature_key='rogue_stroke_of_luck' FOR UPDATE;
  END IF;
  IF v_resource.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_ROGUE_STROKE_OF_LUCK_RESOURCE_REVISION_MISMATCH');
  END IF;
  IF v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_NO_USES_REMAINING');
  END IF;

  -- Re-read the receipt after the resource row lock to serialize against a concurrent retry.
  SELECT * INTO v_receipt FROM gm_s02.receipts
   WHERE id=p_receipt_id AND room_id=v_room.id AND member_id=v_member FOR UPDATE;

  IF p_decision='attack_hit' THEN
    v_new_result:=v_receipt.result||jsonb_build_object(
      'hit',true,'stroke_of_luck_applied',true,
      'stroke_of_luck_original_hit',false,
      'stroke_of_luck_decision','attack_hit'
    );
    UPDATE gm_s02.receipts SET result=v_new_result
     WHERE id=v_receipt.id;
  ELSE
    v_new_result:=v_receipt.result||jsonb_build_object(
      'success',true,'stroke_of_luck_applied',true,
      'stroke_of_luck_original_success',false,
      'stroke_of_luck_decision','ability_success'
    );
    UPDATE gm_s02.receipts SET result=v_new_result
     WHERE id=v_receipt.id;
  END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,
         updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='rogue_stroke_of_luck' AND uses_remaining>0
   RETURNING * INTO v_resource;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_ATOMIC_RESOURCE_SPEND_FAILED';
  END IF;

  v_result:=jsonb_build_object(
    'status','used','feature_key','rogue_stroke_of_luck',
    'decision',p_decision,'receipt_id',p_receipt_id,
    'result',v_new_result,
    'uses_remaining',v_resource.uses_remaining,
    'reset_kind','long_rest','idempotent_replay',false
  );
  RETURN v_result;
END;
$fn$;

ALTER FUNCTION public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text)
  TO authenticated;

COMMIT;
),
  receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id),
  UNIQUE(room_id,member_id,receipt_id)
);
ALTER TABLE gm_s02.rogue_stroke_of_luck_decisions_2014 OWNER TO postgres;
ALTER TABLE gm_s02.rogue_stroke_of_luck_decisions_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.rogue_stroke_of_luck_decisions_2014 FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_rogue_stroke_of_luck_2014(
  p_code text,
  p_invite text,
  p_request_id uuid,
  p_receipt_id uuid,
  p_decision text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_receipt gm_s02.receipts%ROWTYPE;
  v_request_digest text;
  v_operation text;
  v_result jsonb;
  v_new_result jsonb;
  v_encounter_id uuid;
  v_level integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR auth.uid() IS NULL THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_receipt_id IS NULL
     OR p_decision NOT IN ('attack_hit','ability_success') THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_INPUT_INVALID';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_s02:rogue-stroke-of-luck:'||v_room.id::text||':'||v_member::text,0));

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM auth.uid()
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_APPROVED_SHEET_REQUIRED');
  END IF;
  IF translate(lower(coalesce(v_binding.approved_sheet->>'class',
      v_binding.approved_sheet->>'className','')),'çğıöşü','cgiosu') NOT IN ('rogue','duzenbaz')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$'
     OR (v_binding.approved_sheet->>'level')::integer<>20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_LEVEL_20_REQUIRED');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;

  SELECT * INTO v_receipt FROM gm_s02.receipts
   WHERE id=p_receipt_id AND room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.expires_at<=clock_timestamp() THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_RECEIPT_NOT_FOUND');
  END IF;

  v_encounter_id:=nullif(v_receipt.result->>'encounter_id','')::uuid;
  v_operation:=CASE v_receipt.result->>'roll_kind'
    WHEN 'weapon_attack' THEN 'attack'
    WHEN 'ability_check' THEN 'ability_check'
    ELSE 'unsupported' END;

  IF p_decision='attack_hit' THEN
    IF v_operation<>'attack'
       OR v_receipt.result->>'roll_kind'<>'weapon_attack'
       OR coalesce((v_receipt.result->>'hit')::boolean,true)
       OR coalesce((v_receipt.result->>'natural_1')::boolean,false)
       OR v_receipt.result->>'target_actor_id' IS NULL THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_REQUIRES_MISSED_WEAPON_ATTACK');
    END IF;
    IF v_receipt.v5_combat_applied_at IS NOT NULL THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_ATTACK_ALREADY_APPLIED');
    END IF;
  ELSE
    IF v_operation<>'ability_check'
       OR coalesce((v_receipt.result->>'success')::boolean,true)
       OR coalesce(v_receipt.result->>'skill','')='' THEN
      RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_REQUIRES_FAILED_ABILITY_CHECK');
    END IF;
  END IF;

  IF v_encounter_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM gm_combat.encounters e
     WHERE e.room_id=v_room.id AND e.encounter_id=v_encounter_id AND e.status='active'
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_ACTIVE_ENCOUNTER_REQUIRED');
  END IF;

  v_request_digest:='sha256:'||encode(sha256(convert_to(
    p_receipt_id::text||':'||p_decision,'UTF8')),'hex');
  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='rogue_stroke_of_luck' FOR UPDATE;
  IF NOT FOUND THEN
    INSERT INTO gm_s02.class_feature_resources(
      room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
    ) VALUES(v_room.id,v_member,'rogue_stroke_of_luck',1,1,'long_rest',v_binding.revision)
    ON CONFLICT(room_id,member_id,feature_key) DO NOTHING;
    SELECT * INTO v_resource FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member
       AND feature_key='rogue_stroke_of_luck' FOR UPDATE;
  END IF;
  IF v_resource.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','S02_ROGUE_STROKE_OF_LUCK_RESOURCE_REVISION_MISMATCH');
  END IF;
  IF v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROGUE_STROKE_OF_LUCK_NO_USES_REMAINING');
  END IF;

  -- Re-read the receipt after the resource row lock to serialize against a concurrent retry.
  SELECT * INTO v_receipt FROM gm_s02.receipts
   WHERE id=p_receipt_id AND room_id=v_room.id AND member_id=v_member FOR UPDATE;

  IF p_decision='attack_hit' THEN
    v_new_result:=v_receipt.result||jsonb_build_object(
      'hit',true,'stroke_of_luck_applied',true,
      'stroke_of_luck_original_hit',false,
      'stroke_of_luck_decision','attack_hit'
    );
    UPDATE gm_s02.receipts SET result=v_new_result
     WHERE id=v_receipt.id;
  ELSE
    v_new_result:=v_receipt.result||jsonb_build_object(
      'success',true,'stroke_of_luck_applied',true,
      'stroke_of_luck_original_success',false,
      'stroke_of_luck_decision','ability_success'
    );
    UPDATE gm_s02.receipts SET result=v_new_result
     WHERE id=v_receipt.id;
  END IF;

  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=uses_remaining-1,
         updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='rogue_stroke_of_luck' AND uses_remaining>0
   RETURNING * INTO v_resource;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_ATOMIC_RESOURCE_SPEND_FAILED';
  END IF;

  v_result:=jsonb_build_object(
    'status','used','feature_key','rogue_stroke_of_luck',
    'decision',p_decision,'receipt_id',p_receipt_id,
    'result',v_new_result,
    'uses_remaining',v_resource.uses_remaining,
    'reset_kind','long_rest','idempotent_replay',false
  );
  RETURN v_result;
END;
$fn$;

ALTER FUNCTION public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text)
  TO authenticated;

COMMIT;
