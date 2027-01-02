-- D&D 5e 2014 Monk: Diamond Soul (level 14).
-- All six saving throws are proficient; after a failed save, spend 1 Ki to reroll.
BEGIN;

CREATE OR REPLACE FUNCTION gm_combat.has_saving_throw_proficiency_2014(
  p_sheet jsonb,p_ability text
) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SECURITY DEFINER SET search_path=pg_catalog,gm_combat
AS $fn$
DECLARE
  v_ability text:=gm_combat.normalize_ability_2014(p_ability);
  v_prof jsonb;
  v_class text;
  v_level integer;
  v_has boolean:=false;
  v_feats jsonb;
  v_choice jsonb;
BEGIN
  IF v_ability IS NULL OR jsonb_typeof(p_sheet) IS DISTINCT FROM 'object' THEN RETURN false; END IF;
  v_class:=regexp_replace(
    translate(lower(coalesce(p_sheet->>'class',p_sheet->>'className','')),'çğıöşü','cgiosu'),
    '[^a-z0-9]','','g');
  IF v_class IN ('monk','kesis','kesish')
     AND coalesce(p_sheet->>'level','') ~ '^[0-9]{1,2}$' THEN
    v_level:=(p_sheet->>'level')::integer;
    IF v_level BETWEEN 14 AND 20 THEN RETURN true; END IF;
  END IF;

  v_prof:=coalesce(
    p_sheet #> '{classProgressionV1,sheet,savingThrowProficiencies}',
    p_sheet #> '{classProgressionV1,savingThrowProficiencies}',
    p_sheet->'savingThrowProficiencies'
  );
  IF jsonb_typeof(v_prof)='array' THEN
    SELECT EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_prof) AS item(value)
      WHERE gm_combat.normalize_ability_2014(item.value)=v_ability) INTO v_has;
  ELSE
    v_has :=
      (v_class IN ('barbarian','barbar') AND v_ability IN ('str','con')) OR
      (v_class IN ('bard','ozan') AND v_ability IN ('dex','cha')) OR
      (v_class IN ('cleric','rahip') AND v_ability IN ('wis','cha')) OR
      (v_class IN ('druid','dogarahibi') AND v_ability IN ('int','wis')) OR
      (v_class IN ('fighter','savasci') AND v_ability IN ('str','con')) OR
      (v_class IN ('monk','kesis','kesish') AND v_ability IN ('str','dex')) OR
      (v_class='paladin' AND v_ability IN ('wis','cha')) OR
      (v_class IN ('ranger','izci','korucu','avci') AND v_ability IN ('str','dex')) OR
      (v_class IN ('rogue','duzenbaz') AND v_ability IN ('dex','int')) OR
      (v_class IN ('sorcerer','buyucuasli') AND v_ability IN ('con','cha')) OR
      (v_class IN ('warlock','sehhar') AND v_ability IN ('wis','cha')) OR
      (v_class IN ('wizard','buyucu') AND v_ability IN ('int','wis'));
  END IF;
  IF v_has THEN RETURN true; END IF;

  v_feats:=CASE WHEN jsonb_typeof(p_sheet->'featChoices')='array'
    THEN p_sheet->'featChoices' ELSE '[]'::jsonb END;
  IF jsonb_typeof(p_sheet->'asiChoices')='array' THEN
    SELECT coalesce(jsonb_agg(value),'[]'::jsonb) INTO v_feats
      FROM (
        SELECT value FROM jsonb_array_elements(v_feats)
        UNION ALL SELECT value FROM jsonb_array_elements(p_sheet->'asiChoices') WHERE value->>'type'='feat'
      ) AS feat_rows;
  END IF;
  FOR v_choice IN SELECT value FROM jsonb_array_elements(v_feats)
  LOOP
    IF lower(coalesce(v_choice->>'featId',v_choice->>'feat_id','')) IN
         ('feat_phb_2014_resilient','resilient','feat_resilient')
       OR lower(coalesce(v_choice->>'featName',v_choice->>'name','')) LIKE '%resilient%'
       OR lower(coalesce(v_choice->>'featName',v_choice->>'name','')) LIKE '%dirençli%' THEN
      IF gm_combat.normalize_ability_2014(coalesce(v_choice->>'featAbility',v_choice->>'ability'))=v_ability
      THEN RETURN true; END IF;
    END IF;
  END LOOP;
  RETURN false;
END;
$fn$;
ALTER FUNCTION gm_combat.has_saving_throw_proficiency_2014(jsonb,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.has_saving_throw_proficiency_2014(jsonb,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE gm_s02.monk_diamond_soul_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  parent_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id),
  UNIQUE(room_id,member_id,parent_receipt_id)
);
ALTER TABLE gm_s02.monk_diamond_soul_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.monk_diamond_soul_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.monk_diamond_soul_receipts_2014 FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_monk_diamond_soul_reroll_v1(
  p_code text,p_invite text,p_s02_receipt_id uuid,p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_parent gm_s02.receipts%ROWTYPE;
  v_child gm_s02.spell_roll_receipts%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_encounter_id uuid;
  v_existing gm_s02.monk_diamond_soul_receipts_2014%ROWTYPE;
  v_level integer;
  v_ability text;
  v_ability_score integer;
  v_modifier integer;
  v_prof_bonus integer;
  v_save_bonus integer;
  v_natural integer;
  v_natural_b integer;
  v_dice jsonb;
  v_mode text;
  v_total integer;
  v_success boolean;
  v_new_ki integer;
  v_ki_state jsonb;
  v_character jsonb;
  v_digest text;
  v_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'DIAMOND_SOUL_AUTHENTICATED_USER_REQUIRED'; END IF;
  IF p_s02_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_INPUT_INVALID';
  END IF;
  SELECT * INTO v_room FROM public.dnd_rooms
   WHERE room_code=upper(btrim(p_code)) AND invite_key=btrim(coalesce(p_invite,'')) FOR SHARE;
  IF v_room.id IS NULL THEN RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_ROOM_INVALID'); END IF;
  v_member:=gm_s02.member(v_room.id);

  PERFORM pg_advisory_xact_lock(hashtextextended(
    'diamond-soul:'||v_room.id::text||':'||p_request_id::text,0));
  SELECT * INTO v_existing FROM gm_s02.monk_diamond_soul_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id FOR UPDATE;
  v_digest:='sha256:'||encode(sha256(convert_to(
    p_s02_receipt_id::text||':monk_diamond_soul_2014','UTF8')),'hex');
  IF FOUND THEN
    IF v_existing.request_digest<>v_digest THEN
      RETURN jsonb_build_object('status','conflict','error_code','DIAMOND_SOUL_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_existing.result||jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE id=p_s02_receipt_id AND room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_parent.result->>'roll_kind'<>'spell_saving_throw'
     OR v_parent.consumed_at IS NULL OR v_parent.expires_at<=clock_timestamp() THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_FAILED_SAVE_RECEIPT_REQUIRED');
  END IF;
  SELECT * INTO v_child FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_receipt_id AND room_id=v_room.id
     AND member_id=v_member AND kind='saving_throw' FOR UPDATE;
  IF NOT FOUND OR v_child.success IS DISTINCT FROM false THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_FAILED_SAVE_REQUIRED');
  END IF;
  v_encounter_id:=nullif(v_parent.result->>'encounter_id','')::uuid;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id AND status='active'
     AND initiative_state->>'status'='active' FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','conflict','error_code','DIAMOND_SOUL_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id AND actor_id=v_member::text
     AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_state.state_revision IS DISTINCT FROM v_child.target_state_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','DIAMOND_SOUL_TARGET_STATE_CHANGED');
  END IF;
  IF EXISTS (SELECT 1 FROM gm_s02.monk_diamond_soul_receipts_2014
      WHERE room_id=v_room.id AND member_id=v_member AND parent_receipt_id=p_s02_receipt_id) THEN
    RETURN jsonb_build_object('status','conflict','error_code','DIAMOND_SOUL_ALREADY_USED_FOR_RECEIPT');
  END IF;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM gm_s02.uid()
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR regexp_replace(translate(lower(coalesce(v_binding.approved_sheet->>'class',v_binding.approved_sheet->>'className','')),'çğıöşü','cgiosu'),'[^a-z0-9]','','g') NOT IN ('monk','kesis','kesish')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_APPROVED_MONK_REQUIRED');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 14 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_LEVEL_REQUIRED');
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki' FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_NO_KI');
  END IF;

  v_ability:=gm_combat.normalize_ability_2014(v_child.ability);
  IF v_ability IS NULL OR jsonb_typeof(v_binding.approved_sheet->'abilityScores') IS DISTINCT FROM 'object'
     OR coalesce(v_binding.approved_sheet->'abilityScores'->>v_ability,'') !~ '^[0-9]{1,2} SET uses_remaining=v_new_ki,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  v_mode:=coalesce(v_parent.result->>'mode','normal');
  v_natural:=1+floor(random()*20)::integer;
  IF v_mode IN ('advantage','disadvantage') THEN
    v_natural_b:=1+floor(random()*20)::integer;
    v_natural:=CASE WHEN v_mode='advantage' THEN greatest(v_natural,v_natural_b)
      ELSE least(v_natural,v_natural_b) END;
    v_dice:=jsonb_build_array(v_natural,v_natural_b);
  ELSE
    v_dice:=jsonb_build_array(v_natural);
  END IF;
  v_total:=v_natural+v_modifier+v_prof_bonus+v_save_bonus;
  v_success:=NOT coalesce((v_parent.result->>'auto_failure')::boolean,false)
    AND v_total>=v_child.save_dc;

  UPDATE gm_s02.spell_roll_receipts SET natural_roll=v_natural,total=v_total,
    dice=v_dice,success=v_success
   WHERE parent_receipt_id=p_s02_receipt_id AND room_id=v_room.id
     AND member_id=v_member AND kind='saving_throw';
  v_result:=jsonb_build_object(
    'status','committed','feature_key','monk_diamond_soul',
    'parent_receipt_id',p_s02_receipt_id,'original_natural_roll',v_child.natural_roll,
    'reroll_natural',v_natural,'reroll_dice',v_dice,'mode',v_mode,
    'ability',v_ability,'ability_modifier',v_modifier,
    'proficiency_bonus',v_prof_bonus,'saving_throw_bonus',v_save_bonus,
    'total',v_total,'save_dc',v_child.save_dc,
    'success',v_success,'ki_spent',1,'ki_remaining',v_new_ki,
    'second_roll_is_final',true
  );
  UPDATE gm_s02.receipts SET result=result||jsonb_build_object(
    'natural',v_natural,'dice',v_dice,'total',v_total,
    'success',v_success,'diamond_soul',v_result
  ) WHERE id=p_s02_receipt_id AND room_id=v_room.id AND member_id=v_member;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',
    format('Elmas Ruh · %s kurtulma atışını yeniden attı · D20 [%s] · Toplam %s / DC %s · %s · 1 Ki harcandı',
      CASE v_ability WHEN 'str' THEN 'Güç' WHEN 'dex' THEN 'Çeviklik'
        WHEN 'con' THEN 'Dayanıklılık' WHEN 'int' THEN 'Zekâ'
        WHEN 'wis' THEN 'Bilgelik' ELSE 'Karizma' END,
      array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
      v_total,v_child.save_dc,CASE WHEN v_success THEN 'BAŞARILI' ELSE 'BAŞARISIZ' END),
    'party');

  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DIAMOND_SOUL_PLAYER_CHARACTER_MISSING'; END IF;
  v_ki_state:=jsonb_build_object('max',v_level,'current',v_new_ki,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_ki_state),true);
  UPDATE public.dnd_players SET character=v_character WHERE id=v_member AND room_id=v_room.id;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(approved_sheet,'{classResources}',
    coalesce(approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
    coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
    jsonb_build_object('current',v_new_ki,'maximum',v_level,
      'recharge','short_or_long_rest','last_spent_turn_id',null),true),
    state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id
     AND actor_id=v_member::text AND actor_type='player';

  INSERT INTO gm_s02.monk_diamond_soul_receipts_2014(
    room_id,member_id,parent_receipt_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_s02_receipt_id,p_request_id,v_digest,v_result);
  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid)
  TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_APPROVED_MONK_REQUIRED');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 14 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_LEVEL_REQUIRED');
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki' FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_NO_KI');
  END IF;

  v_new_ki:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources SET uses_remaining=v_new_ki,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  v_natural:=1+floor(random()*20)::integer;
  v_total:=v_natural+coalesce(v_child.ability_modifier,0)+coalesce(v_child.proficiency_bonus,0)
    +coalesce(v_child.saving_throw_bonus,0);
  v_success:=v_total>=v_child.save_dc;

  UPDATE gm_s02.spell_roll_receipts SET natural_roll=v_natural,total=v_total,
    dice=jsonb_build_array(v_natural),success=v_success
   WHERE parent_receipt_id=p_s02_receipt_id AND room_id=v_room.id
     AND member_id=v_member AND kind='saving_throw';
  v_result:=jsonb_build_object(
    'status','committed','feature_key','monk_diamond_soul',
    'parent_receipt_id',p_s02_receipt_id,'original_natural_roll',v_child.natural_roll,
    'reroll_natural',v_natural,'total',v_total,'save_dc',v_child.save_dc,
    'success',v_success,'ki_spent',1,'ki_remaining',v_new_ki,
    'second_roll_is_final',true
  );
  UPDATE gm_s02.receipts SET result=result||jsonb_build_object(
    'natural',v_natural,'dice',jsonb_build_array(v_natural),'total',v_total,
    'success',v_success,'diamond_soul',v_result
  ) WHERE id=p_s02_receipt_id AND room_id=v_room.id AND member_id=v_member;

  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DIAMOND_SOUL_PLAYER_CHARACTER_MISSING'; END IF;
  v_ki_state:=jsonb_build_object('max',v_level,'current',v_new_ki,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_ki_state),true);
  UPDATE public.dnd_players SET character=v_character WHERE id=v_member AND room_id=v_room.id;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(approved_sheet,'{classResources}',
    coalesce(approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
    coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
    jsonb_build_object('current',v_new_ki,'maximum',v_level,
      'recharge','short_or_long_rest','last_spent_turn_id',null),true),
    state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND actor_id=v_member::text AND actor_type='player';

  INSERT INTO gm_s02.monk_diamond_soul_receipts_2014(
    room_id,member_id,parent_receipt_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_s02_receipt_id,p_request_id,v_digest,v_result);
  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid)
  TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_SAVE_SNAPSHOT_INVALID');
  END IF;
  v_ability_score:=(v_binding.approved_sheet->'abilityScores'->>v_ability)::integer;
  IF v_ability_score NOT BETWEEN 3 AND 30 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_SAVE_SNAPSHOT_INVALID');
  END IF;
  v_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
  v_prof_bonus:=2+floor((v_level-1)::numeric/4)::integer;
  v_save_bonus:=gm_combat.saving_throw_bonus_2014(v_binding.approved_sheet,v_ability);
  v_new_ki:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources SET uses_remaining=v_new_ki,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  v_natural:=1+floor(random()*20)::integer;
  v_total:=v_natural+coalesce(v_child.ability_modifier,0)+coalesce(v_child.proficiency_bonus,0)
    +coalesce(v_child.saving_throw_bonus,0);
  v_success:=v_total>=v_child.save_dc;

  UPDATE gm_s02.spell_roll_receipts SET natural_roll=v_natural,total=v_total,
    dice=jsonb_build_array(v_natural),success=v_success
   WHERE parent_receipt_id=p_s02_receipt_id AND room_id=v_room.id
     AND member_id=v_member AND kind='saving_throw';
  v_result:=jsonb_build_object(
    'status','committed','feature_key','monk_diamond_soul',
    'parent_receipt_id',p_s02_receipt_id,'original_natural_roll',v_child.natural_roll,
    'reroll_natural',v_natural,'total',v_total,'save_dc',v_child.save_dc,
    'success',v_success,'ki_spent',1,'ki_remaining',v_new_ki,
    'second_roll_is_final',true
  );
  UPDATE gm_s02.receipts SET result=result||jsonb_build_object(
    'natural',v_natural,'dice',jsonb_build_array(v_natural),'total',v_total,
    'success',v_success,'diamond_soul',v_result
  ) WHERE id=p_s02_receipt_id AND room_id=v_room.id AND member_id=v_member;

  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DIAMOND_SOUL_PLAYER_CHARACTER_MISSING'; END IF;
  v_ki_state:=jsonb_build_object('max',v_level,'current',v_new_ki,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_ki_state),true);
  UPDATE public.dnd_players SET character=v_character WHERE id=v_member AND room_id=v_room.id;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(approved_sheet,'{classResources}',
    coalesce(approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
    coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
    jsonb_build_object('current',v_new_ki,'maximum',v_level,
      'recharge','short_or_long_rest','last_spent_turn_id',null),true),
    state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND actor_id=v_member::text AND actor_type='player';

  INSERT INTO gm_s02.monk_diamond_soul_receipts_2014(
    room_id,member_id,parent_receipt_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_s02_receipt_id,p_request_id,v_digest,v_result);
  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid)
  TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_APPROVED_MONK_REQUIRED');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 14 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_LEVEL_REQUIRED');
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki' FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_NO_KI');
  END IF;

  v_new_ki:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources SET uses_remaining=v_new_ki,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  v_natural:=1+floor(random()*20)::integer;
  v_total:=v_natural+coalesce(v_child.ability_modifier,0)+coalesce(v_child.proficiency_bonus,0)
    +coalesce(v_child.saving_throw_bonus,0);
  v_success:=v_total>=v_child.save_dc;

  UPDATE gm_s02.spell_roll_receipts SET natural_roll=v_natural,total=v_total,
    dice=jsonb_build_array(v_natural),success=v_success
   WHERE parent_receipt_id=p_s02_receipt_id AND room_id=v_room.id
     AND member_id=v_member AND kind='saving_throw';
  v_result:=jsonb_build_object(
    'status','committed','feature_key','monk_diamond_soul',
    'parent_receipt_id',p_s02_receipt_id,'original_natural_roll',v_child.natural_roll,
    'reroll_natural',v_natural,'total',v_total,'save_dc',v_child.save_dc,
    'success',v_success,'ki_spent',1,'ki_remaining',v_new_ki,
    'second_roll_is_final',true
  );
  UPDATE gm_s02.receipts SET result=result||jsonb_build_object(
    'natural',v_natural,'dice',jsonb_build_array(v_natural),'total',v_total,
    'success',v_success,'diamond_soul',v_result
  ) WHERE id=p_s02_receipt_id AND room_id=v_room.id AND member_id=v_member;

  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DIAMOND_SOUL_PLAYER_CHARACTER_MISSING'; END IF;
  v_ki_state:=jsonb_build_object('max',v_level,'current',v_new_ki,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_ki_state),true);
  UPDATE public.dnd_players SET character=v_character WHERE id=v_member AND room_id=v_room.id;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(approved_sheet,'{classResources}',
    coalesce(approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
    coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
    jsonb_build_object('current',v_new_ki,'maximum',v_level,
      'recharge','short_or_long_rest','last_spent_turn_id',null),true),
    state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND actor_id=v_member::text AND actor_type='player';

  INSERT INTO gm_s02.monk_diamond_soul_receipts_2014(
    room_id,member_id,parent_receipt_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_s02_receipt_id,p_request_id,v_digest,v_result);
  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_monk_diamond_soul_reroll_v1(text,text,uuid,uuid)
  TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
