-- D&D 5e 2014 Fighter Indomitable: reroll failed saving throws,
-- including spell and concentration saves, with a long-rest pool.
BEGIN;
ALTER TABLE gm_s02.class_feature_resources
  DROP CONSTRAINT IF EXISTS class_feature_resources_feature_key_check;
ALTER TABLE gm_s02.class_feature_resources ADD CONSTRAINT class_feature_resources_feature_key_check
  CHECK (feature_key IN ('second_wind','barbarian_rage','monk_ki','fighter_action_surge','fighter_indomitable'));

CREATE TABLE gm_s02.fighter_indomitable_reroll_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  parent_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE RESTRICT,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id), UNIQUE(room_id,member_id,parent_receipt_id)
);
ALTER TABLE gm_s02.fighter_indomitable_reroll_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_indomitable_reroll_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_indomitable_reroll_receipts_2014 FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION gm_s02.fighter_indomitable_uses_2014(p_fighter_level integer)
RETURNS integer LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path=pg_catalog
AS $fn$
  SELECT CASE WHEN p_fighter_level>=17 THEN 3 WHEN p_fighter_level>=13 THEN 2
              WHEN p_fighter_level>=9 THEN 1 ELSE 0 END
$fn$;
ALTER FUNCTION gm_s02.fighter_indomitable_uses_2014(integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_indomitable_uses_2014(integer)
  FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION public.s02_fighter_indomitable_reroll_v1(
  p_code text,p_invite text,p_s02_receipt_id uuid,p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_binding_revision bigint;
  v_approved_sheet jsonb;
  v_parent gm_s02.receipts%ROWTYPE;
  v_child gm_s02.spell_roll_receipts%ROWTYPE;
  v_permit gm_s02.permits%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_existing gm_s02.fighter_indomitable_reroll_receipts_2014%ROWTYPE;
  v_encounter_id uuid;
  v_is_spell_save boolean:=false;
  v_level integer;
  v_fighter_level integer;
  v_max_uses integer;
  v_proficient boolean;
  v_ability text;
  v_ability_score integer;
  v_modifier integer;
  v_prof_bonus integer;
  v_save_bonus integer;
  v_dc integer;
  v_natural integer;
  v_natural_b integer;
  v_dice jsonb;
  v_mode text;
  v_total integer;
  v_success boolean;
  v_auto_failure boolean:=false;
  v_new_uses integer;
  v_initial_uses integer;
  v_new_state_revision bigint;
  v_indomitable_state jsonb;
  v_character jsonb;
  v_digest text;
  v_result jsonb;
  v_parent_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_AUTHENTICATED_USER_REQUIRED'; END IF;
  IF p_s02_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room FROM public.dnd_rooms
   WHERE room_code=upper(btrim(p_code))
     AND invite_key=btrim(coalesce(p_invite,'')) FOR SHARE;
  IF v_room.id IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_ROOM_INVALID');
  END IF;
  v_member:=gm_s02.member(v_room.id);

  PERFORM pg_advisory_xact_lock(hashtextextended(
    'fighter-indomitable:'||v_room.id::text||':'||p_request_id::text,0));
  SELECT * INTO v_existing FROM gm_s02.fighter_indomitable_reroll_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id FOR UPDATE;
  v_digest:='sha256:'||encode(sha256(convert_to(
    p_s02_receipt_id::text||':fighter_indomitable_2014','UTF8')),'hex');
  IF FOUND THEN
    IF v_existing.request_digest<>v_digest THEN
      RETURN jsonb_build_object('status','conflict','error_code','FIGHTER_INDOMITABLE_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_existing.result||jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT * INTO v_existing FROM gm_s02.fighter_indomitable_reroll_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND parent_receipt_id=p_s02_receipt_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN v_existing.result||jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE id=p_s02_receipt_id AND room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_parent.consumed_at IS NULL OR v_parent.expires_at<=clock_timestamp() THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_FAILED_SAVE_RECEIPT_REQUIRED');
  END IF;
  -- Recheck after locking the parent receipt so concurrent request IDs cannot
  -- both spend Ki against the same failed saving throw.
  SELECT * INTO v_existing FROM gm_s02.fighter_indomitable_reroll_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND parent_receipt_id=p_s02_receipt_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN v_existing.result||jsonb_build_object('idempotent_replay',true);
  END IF;
  v_parent_result:=v_parent.result;
  v_is_spell_save:=v_parent_result->>'roll_kind'='spell_saving_throw';
  IF v_parent_result->>'roll_kind'='concentration_save' THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_USE_CONCENTRATION_DECISION_RPC');
  END IF;

  IF v_is_spell_save THEN
    SELECT * INTO v_child FROM gm_s02.spell_roll_receipts
     WHERE parent_receipt_id=p_s02_receipt_id AND room_id=v_room.id
       AND member_id=v_member AND kind='saving_throw' FOR UPDATE;
    IF NOT FOUND OR v_child.success IS DISTINCT FROM false THEN
      RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_FAILED_SAVE_REQUIRED');
    END IF;
    v_encounter_id:=nullif(v_parent_result->>'encounter_id','')::uuid;
    SELECT * INTO v_encounter FROM gm_combat.encounters
     WHERE room_id=v_room.id AND encounter_id=v_encounter_id AND status='active'
       AND initiative_state->>'status'='active' FOR UPDATE;
    IF NOT FOUND THEN
      RETURN jsonb_build_object('status','conflict','error_code','FIGHTER_INDOMITABLE_ENCOUNTER_NOT_ACTIVE');
    END IF;
    SELECT * INTO v_state FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter_id
       AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
    IF NOT FOUND OR v_state.state_revision IS DISTINCT FROM v_child.target_state_revision THEN
      RETURN jsonb_build_object('status','conflict','error_code','FIGHTER_INDOMITABLE_TARGET_STATE_CHANGED');
    END IF;
    v_ability:=gm_combat.normalize_ability_2014(v_child.ability);
    v_dc:=v_child.save_dc;
    v_auto_failure:=coalesce((v_parent_result->>'auto_failure')::boolean,false);
    v_mode:=coalesce(v_parent_result->>'mode','normal');
  ELSE
    SELECT * INTO v_permit FROM gm_s02.permits WHERE id=v_parent.permit_id AND room_id=v_room.id
      AND member_id=v_member FOR SHARE;
    SELECT * INTO v_roll_request FROM gm_s02.roll_requests
      WHERE permit_id=v_parent.permit_id AND room_id=v_room.id AND member_id=v_member FOR SHARE;
    IF NOT FOUND OR v_permit.is_saving_throw IS DISTINCT FROM true
       OR v_parent_result->>'saving_throw' IS DISTINCT FROM 'true'
       OR v_parent_result->>'save_kind' IS DISTINCT FROM 'kurtarma'
       OR v_parent_result->>'success' IS DISTINCT FROM 'false' THEN
      RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_FAILED_SAVE_REQUIRED');
    END IF;
    v_ability:=gm_combat.normalize_ability_2014(v_parent_result->>'ability');
    v_dc:=nullif(v_roll_request.rpc_result #>> '{result,dc}','')::integer;
    v_mode:=coalesce(v_parent_result->>'mode','normal');
    v_auto_failure:=coalesce((v_parent_result->>'auto_failure')::boolean,false);
  END IF;

  IF v_ability IS NULL OR v_dc IS NULL OR v_dc NOT BETWEEN 1 AND 99 THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_SAVE_SNAPSHOT_INVALID');
  END IF;
  IF v_auto_failure THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_AUTOMATIC_FAILURE_NOT_REROLLABLE');
  END IF;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM gm_s02.uid() THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_PLAYER_BINDING_INVALID');
  END IF;
  IF v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_APPROVED_SHEET_STALE');
  END IF;
  IF coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_CHARACTER_LEVEL_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  v_fighter_level:=gm_s02.fighter_action_surge_level_2014(v_binding.approved_sheet);
  IF v_fighter_level NOT BETWEEN 9 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_LEVEL_REQUIRED');
  END IF;
  v_max_uses:=gm_s02.fighter_indomitable_uses_2014(v_fighter_level);
  v_ability_score:=nullif(v_binding.approved_sheet->'abilityScores'->>v_ability,'')::integer;
  IF v_ability_score IS NULL OR v_ability_score NOT BETWEEN 3 AND 30 THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_SAVE_SNAPSHOT_INVALID');
  END IF;
  v_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
  v_prof_bonus:=2+floor((v_level-1)::numeric/4)::integer;
  v_proficient:=gm_combat.has_saving_throw_proficiency_2014(v_binding.approved_sheet,v_ability);
  v_save_bonus:=gm_combat.saving_throw_bonus_2014(v_binding.approved_sheet,v_ability);

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable' FOR UPDATE;
  IF NOT FOUND THEN
    v_initial_uses:=coalesce(
      nullif(v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}','')::integer,
      v_max_uses
    );
    IF v_initial_uses NOT BETWEEN 0 AND v_max_uses THEN
      RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_RESOURCE_SNAPSHOT_INVALID');
    END IF;
    INSERT INTO gm_s02.class_feature_resources(room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision)
    VALUES(v_room.id,v_member,'fighter_indomitable',v_max_uses,v_initial_uses,'long_rest',v_binding.revision)
    ON CONFLICT(room_id,member_id,feature_key) DO NOTHING;
    SELECT * INTO v_resource FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable' FOR UPDATE;
  ELSE
    UPDATE gm_s02.class_feature_resources
       SET maximum_uses=v_max_uses,uses_remaining=least(uses_remaining,v_max_uses),
           reset_kind='long_rest',source_revision=v_binding.revision,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
    SELECT * INTO v_resource FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable' FOR UPDATE;
  END IF;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_max_uses
     OR v_resource.reset_kind IS DISTINCT FROM 'long_rest' OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_NO_USES');
  END IF;

  v_natural:=1+floor(random()*20)::integer;
  IF v_mode IN ('advantage','disadvantage') THEN
    v_natural_b:=1+floor(random()*20)::integer;
    v_natural:=CASE WHEN v_mode='advantage' THEN greatest(v_natural,v_natural_b)
      ELSE least(v_natural,v_natural_b) END;
    v_dice:=jsonb_build_array(v_natural,v_natural_b);
  ELSE
    v_dice:=jsonb_build_array(v_natural);
  END IF;
  v_total:=v_natural+v_modifier+CASE WHEN v_proficient THEN v_prof_bonus ELSE 0 END+v_save_bonus;
  v_success:=NOT v_auto_failure AND v_total>=v_dc;

  v_new_uses:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources SET uses_remaining=v_new_uses,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';

  -- Character updates invalidate the previous approval and advance the binding
  -- revision. Re-approve the synchronized sheet before updating combat state.
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_PLAYER_CHARACTER_MISSING'; END IF;
  v_indomitable_state:=jsonb_build_object('max',v_max_uses,'current',v_new_uses,'recharge','long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('fighter.indomitable',v_indomitable_state),true);
  UPDATE public.dnd_players SET character=v_character WHERE id=v_member AND room_id=v_room.id;
  UPDATE gm_s02.bindings
     SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
       coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('fighter.indomitable',v_indomitable_state),true),
         approved_revision=revision
   WHERE room_id=v_room.id AND member_id=v_member
   RETURNING revision,approved_sheet INTO v_binding_revision,v_approved_sheet;
  IF v_binding_revision IS NULL OR v_approved_sheet IS NULL THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_APPROVED_SHEET_SYNC_FAILED';
  END IF;
  UPDATE gm_s02.class_feature_resources SET source_revision=v_binding_revision
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';

  -- Keep the active combatant's approved snapshot and Yılmaz resource in step with
  -- the binding revision. Spell-save child receipts follow the new state revision.
  IF v_is_spell_save THEN
    v_new_state_revision:=v_state.state_revision+1;
    UPDATE gm_combat.combatant_states SET
      sheet_snapshot=v_approved_sheet,source_revision=v_binding_revision,
      resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),'{fighter_indomitable}',
        jsonb_build_object('current',v_new_uses,'maximum',v_max_uses,
          'recharge','long_rest','last_spent_turn_id',null),true),
      state_revision=v_new_state_revision,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND encounter_id=v_encounter_id
       AND actor_id=v_member::text AND state_revision=v_state.state_revision;
    IF NOT FOUND THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;
    UPDATE gm_s02.spell_roll_receipts SET natural_roll=v_natural,total=v_total,
      dice=v_dice,success=v_success,target_state_revision=v_new_state_revision,
      sheet_revision=v_binding_revision
     WHERE parent_receipt_id=p_s02_receipt_id AND room_id=v_room.id
       AND member_id=v_member AND kind='saving_throw';
  ELSE
    SELECT * INTO v_encounter FROM gm_combat.encounters
     WHERE room_id=v_room.id AND status='active'
       AND initiative_state->>'status'='active'
     ORDER BY updated_at DESC LIMIT 1 FOR UPDATE;
    IF FOUND THEN
      SELECT * INTO v_state FROM gm_combat.combatant_states
       WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
         AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
      IF FOUND THEN
        v_new_state_revision:=v_state.state_revision+1;
        UPDATE gm_combat.combatant_states SET
          sheet_snapshot=v_approved_sheet,source_revision=v_binding_revision,
          resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),'{fighter_indomitable}',
            jsonb_build_object('current',v_new_uses,'maximum',v_max_uses,
              'recharge','long_rest','last_spent_turn_id',null),true),
          state_revision=v_new_state_revision,updated_at=clock_timestamp()
         WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
           AND actor_id=v_member::text AND state_revision=v_state.state_revision;
        IF NOT FOUND THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;
      END IF;
    END IF;
  END IF;

  v_result:=jsonb_build_object(
    'status','committed','feature_key','fighter_indomitable',
    'parent_receipt_id',p_s02_receipt_id,'original_natural_roll',v_parent_result->>'natural',
    'reroll_natural',v_natural,'reroll_dice',v_dice,'mode',v_mode,
    'ability',v_ability,'ability_modifier',v_modifier,'proficiency_bonus',v_prof_bonus,'proficient',v_proficient,
    'saving_throw_bonus',v_save_bonus,'total',v_total,'save_dc',v_dc,'success',v_success,
    'uses_spent',1,'uses_remaining',v_new_uses,'second_roll_is_final',true,
    'sheet_revision',v_binding_revision,'target_state_revision',v_new_state_revision
  );
  v_parent_result:=v_parent_result||jsonb_build_object(
    'natural',v_natural,'dice',v_dice,'total',v_total,'success',v_success,
    'modifier',v_modifier+CASE WHEN v_proficient THEN v_prof_bonus ELSE 0 END+v_save_bonus,
    'sheet_revision',v_binding_revision,'fighter_indomitable',v_result
  );
  IF v_is_spell_save THEN
    v_parent_result:=v_parent_result||jsonb_build_object('target_state_revision',v_new_state_revision);
  END IF;
  UPDATE gm_s02.receipts SET result=v_parent_result
   WHERE id=p_s02_receipt_id AND room_id=v_room.id AND member_id=v_member;

  IF NOT v_is_spell_save THEN
    UPDATE gm_s02.roll_requests SET rpc_result=rpc_result||jsonb_build_object(
      'result',coalesce(rpc_result->'result','{}'::jsonb)||jsonb_build_object(
        'natural',v_natural,'dice',v_dice,'total',v_total,'success',v_success,
        'modifier',v_modifier+CASE WHEN v_proficient THEN v_prof_bonus ELSE 0 END+v_save_bonus,
        'sheet_revision',v_binding_revision,'fighter_indomitable',v_result
      )
    ) WHERE permit_id=v_parent.permit_id AND room_id=v_room.id AND member_id=v_member;
  END IF;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',
    format('Yılmaz · %s kurtulma atışını yeniden attı · D20 [%s] · Toplam %s / DC %s · %s · 1 kullanım harcandı',
      CASE v_ability WHEN 'str' THEN 'Güç' WHEN 'dex' THEN 'Çeviklik'
        WHEN 'con' THEN 'Dayanıklılık' WHEN 'int' THEN 'Zekâ'
        WHEN 'wis' THEN 'Bilgelik' ELSE 'Karizma' END,
      array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
      v_total,v_dc,CASE WHEN v_success THEN 'BAŞARILI' ELSE 'BAŞARISIZ' END),
    'party');

  INSERT INTO gm_s02.fighter_indomitable_reroll_receipts_2014(
    room_id,member_id,parent_receipt_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_s02_receipt_id,p_request_id,v_digest,v_result);
  RETURN v_result;
END;
$function$;
ALTER FUNCTION public.s02_fighter_indomitable_reroll_v1(text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_indomitable_reroll_v1(text,text,uuid,uuid) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_fighter_indomitable_reroll_v1(text,text,uuid,uuid) TO authenticated;


DO $patch_fighter_indomitable_long_rest_2014$
DECLARE v_definition text; v_old text; v_new text;
BEGIN
  v_definition:=pg_get_functiondef('public.s02_apply_class_feature_rest_v1(text,text,text)'::regprocedure);
  IF position('v_indomitable_uses integer;' IN v_definition)=0 THEN
    v_old:='  v_binding gm_s02.bindings%ROWTYPE;';
    IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_REST_DECLARATION_ANCHOR_MISSING'; END IF;
    v_definition:=replace(v_definition,v_old,v_old||E'\n  v_indomitable_uses integer;');
  END IF;
  v_old:=E'  IF EXISTS (\n'
    ||E'    SELECT 1 FROM gm_combat.encounters\n'
    ||E'     WHERE room_id=v_room.id AND status IN (''collecting_initiative'',''active'',''paused'')\n'
    ||E'  ) THEN RAISE EXCEPTION ''S02_CLASS_FEATURE_REST_COMBAT_ACTIVE''; END IF;';
  v_new:=v_old||E'\n\n'
    ||E'  IF v_request_data->>''kind''=''long'' AND v_class IN (''fighter'',''savasci'') THEN\n'
    ||E'    v_indomitable_uses:=gm_s02.fighter_indomitable_uses_2014(gm_s02.fighter_action_surge_level_2014(v_binding.approved_sheet));\n'
    ||E'    IF v_indomitable_uses>0 THEN\n'
    ||E'      INSERT INTO gm_s02.class_feature_resources(room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision,last_rest_request_id)\n'
    ||E'      VALUES(v_room.id,v_member,''fighter_indomitable'',v_indomitable_uses,v_indomitable_uses,''long_rest'',v_binding.revision,p_request_id)\n'
    ||E'      ON CONFLICT(room_id,member_id,feature_key) DO UPDATE SET maximum_uses=EXCLUDED.maximum_uses,uses_remaining=EXCLUDED.uses_remaining,reset_kind=''long_rest'',source_revision=EXCLUDED.source_revision,last_rest_request_id=EXCLUDED.last_rest_request_id,updated_at=clock_timestamp()\n'
    ||E'      WHERE gm_s02.class_feature_resources.last_rest_request_id IS DISTINCT FROM EXCLUDED.last_rest_request_id;\n'
    ||E'      UPDATE public.dnd_players player SET character=jsonb_set(coalesce(player.character,''{}''::jsonb),''{classResources}'',coalesce(player.character->''classResources'',''{}''::jsonb)||jsonb_build_object(''fighter.indomitable'',jsonb_build_object(''max'',v_indomitable_uses,''current'',v_indomitable_uses,''recharge'',''long_rest'')),true) WHERE player.id=v_member AND player.room_id=v_room.id AND player.role=''player'';\n'
    ||E'    END IF;\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_REST_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new); EXECUTE v_definition;
END;
$patch_fighter_indomitable_long_rest_2014$;


DO $patch_fighter_indomitable_concentration_roll_2014$
DECLARE v_definition text; v_old text; v_new text;
BEGIN
  v_definition:=pg_get_functiondef('public.s02_roll_concentration_save_v1(text,text,uuid)'::regprocedure);
  v_old:=$old$
  v_war_caster boolean:=false;
  v_diamond_soul_reroll_available boolean:=false;
  v_ki_remaining integer;
  v_die_a integer;
$old$;
  v_new:=$new$
  v_war_caster boolean:=false;
  v_diamond_soul_reroll_available boolean:=false;
  v_ki_remaining integer;
  v_fighter_indomitable_reroll_available boolean:=false;
  v_fighter_indomitable_uses integer;
  v_fighter_indomitable_remaining integer;
  v_fighter_level integer;
  v_indomitable_resource gm_s02.class_feature_resources%ROWTYPE;
  v_die_a integer;
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_DECLARATION_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$
  IF NOT v_success AND NOT v_diamond_soul_reroll_available THEN
$old$;
  v_new:=$new$
  IF NOT v_success THEN
    v_fighter_level:=gm_s02.fighter_action_surge_level_2014(v_sheet);
    v_fighter_indomitable_uses:=gm_s02.fighter_indomitable_uses_2014(v_fighter_level);
    IF v_fighter_indomitable_uses>0 THEN
      SELECT * INTO v_indomitable_resource FROM gm_s02.class_feature_resources
       WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable' FOR UPDATE;
      IF FOUND THEN
        IF v_indomitable_resource.source_revision IS NOT DISTINCT FROM v_binding.revision
           AND v_indomitable_resource.reset_kind='long_rest'
           AND v_indomitable_resource.maximum_uses=v_fighter_indomitable_uses THEN
          v_fighter_indomitable_remaining:=v_indomitable_resource.uses_remaining;
        END IF;
      ELSE
        v_fighter_indomitable_remaining:=coalesce(
          CASE WHEN coalesce(v_player.character #>> '{classResources,fighter.indomitable,current}','') ~ '^[0-9]{1,2}
    END IF;
  END IF;
  IF NOT v_success AND NOT v_diamond_soul_reroll_available AND NOT v_fighter_indomitable_reroll_available THEN
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_FAILURE_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=$old$
    'status',CASE WHEN v_diamond_soul_reroll_available THEN 'reroll_available' ELSE 'resolved' END,
$old$;
  v_new:=$new$
    'status',CASE WHEN v_diamond_soul_reroll_available OR v_fighter_indomitable_reroll_available THEN 'reroll_available' ELSE 'resolved' END,
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_STATUS_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=$old$
    'diamond_soul_reroll_available',v_diamond_soul_reroll_available,'dice',
$old$;
  v_new:=$new$
    'diamond_soul_reroll_available',v_diamond_soul_reroll_available,
    'fighter_indomitable_reroll_available',v_fighter_indomitable_reroll_available,
    'fighter_indomitable_uses_remaining',v_fighter_indomitable_remaining,'dice',
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_RESULT_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=$old$
    'concentration_now',CASE WHEN v_success OR v_diamond_soul_reroll_available
      THEN v_pending.spell_id ELSE '' END,
$old$;
  v_new:=$new$
    'concentration_now',CASE WHEN v_success OR v_diamond_soul_reroll_available OR v_fighter_indomitable_reroll_available
      THEN v_pending.spell_id ELSE '' END,
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_MARKER_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=$old$
    v_total,CASE WHEN v_diamond_soul_reroll_available THEN 'ELMAS RUH SEÇİMİ BEKLENİYOR'
      WHEN v_success THEN 'ODAKLANMA SÜRÜYOR' ELSE 'ODAKLANMA KIRILDI' END
$old$;
  v_new:=$new$
    v_total,CASE WHEN v_diamond_soul_reroll_available THEN 'ELMAS RUH SEÇİMİ BEKLENİYOR'
      WHEN v_fighter_indomitable_reroll_available THEN 'YILMAZ SEÇİMİ BEKLENİYOR'
      WHEN v_success THEN 'ODAKLANMA SÜRÜYOR' ELSE 'ODAKLANMA KIRILDI' END
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_MESSAGE_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new); EXECUTE v_definition;
END;
$patch_fighter_indomitable_concentration_roll_2014$;


CREATE TABLE gm_s02.fighter_indomitable_concentration_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  save_id uuid NOT NULL REFERENCES gm_combat.pending_concentration_saves(save_id) ON DELETE RESTRICT,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id), UNIQUE(room_id,member_id,save_id)
);
ALTER TABLE gm_s02.fighter_indomitable_concentration_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_indomitable_concentration_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_indomitable_concentration_receipts_2014 FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION public.s02_fighter_indomitable_concentration_decide_v1(
  p_code text,p_invite text,p_save_id uuid,p_request_id uuid,p_use_indomitable boolean
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_encounter_id uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_pending gm_combat.pending_concentration_saves%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_parent_result jsonb;
  v_initial_result jsonb;
  v_result jsonb;
  v_indomitable_result jsonb;
  v_character jsonb;
  v_approved_sheet jsonb;
  v_indomitable_state jsonb;
  v_digest text;
  v_existing_digest text;
  v_level integer;
  v_fighter_level integer;
  v_max_uses integer;
  v_con integer;
  v_modifier integer;
  v_prof_bonus integer;
  v_save_bonus integer;
  v_binding_revision bigint;
  v_proficient boolean;
  v_mode text;
  v_natural integer;
  v_natural_b integer;
  v_dice jsonb;
  v_total integer;
  v_success boolean:=false;
  v_initial_uses integer;
  v_new_uses integer;
  v_new_state_revision bigint;
  v_encounter_revision bigint;
  v_message text;
  v_event_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_save_id IS NULL OR p_request_id IS NULL OR p_use_indomitable IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_INPUT_INVALID');
  END IF;

  SELECT * INTO v_room FROM public.dnd_rooms
   WHERE room_code=upper(btrim(p_code)) AND invite_key=btrim(coalesce(p_invite,''))
   FOR SHARE;
  IF v_room.id IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_ROOM_INVALID');
  END IF;
  v_member:=gm_s02.member(v_room.id);
  IF v_member IS NULL OR gm_s02.uid() IS DISTINCT FROM auth.uid() THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_PLAYER_BINDING_INVALID');
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(
    'fighter-indomitable-concentration:'||v_room.id::text||':'||p_save_id::text,0));
  v_digest:='sha256:'||encode(sha256(convert_to(
    p_save_id::text||':'||p_use_indomitable::text||':fighter_indomitable_concentration_2014','UTF8')),'hex');
  -- The private decision ledger makes retries safe and permits only one decision
  -- for a failed concentration save, even when the client uses another request ID.
  IF EXISTS (
    SELECT 1 FROM gm_s02.fighter_indomitable_concentration_receipts_2014
     WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
  ) THEN
    SELECT result,request_digest INTO v_result,v_existing_digest
      FROM gm_s02.fighter_indomitable_concentration_receipts_2014
     WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id;
    IF v_existing_digest IS DISTINCT FROM v_digest THEN
      RETURN jsonb_build_object('status','conflict','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_result||jsonb_build_object('idempotent_replay',true);
  END IF;
  SELECT result INTO v_result
    FROM gm_s02.fighter_indomitable_concentration_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND save_id=p_save_id;
  IF FOUND THEN
    RETURN v_result||jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT encounter_id INTO v_encounter_id
    FROM gm_combat.pending_concentration_saves
   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member;
  IF v_encounter_id IS NULL THEN
    RETURN jsonb_build_object('status','not_found','error_code','S02_CONCENTRATION_SAVE_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id AND status='active'
     AND initiative_state->>'status'='active' FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','stale','error_code','S02_CONCENTRATION_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_pending FROM gm_combat.pending_concentration_saves
   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_pending.status<>'reroll_available'
     OR v_pending.result->>'status'<>'reroll_available'
     OR v_pending.result->>'success'<>'false'
     OR v_pending.result->>'fighter_indomitable_reroll_available' IS DISTINCT FROM 'true'
     OR v_pending.receipt_id IS NULL THEN
    RETURN jsonb_build_object('status','stale','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_DECISION_NOT_PENDING');
  END IF;

  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF NOT FOUND OR coalesce(v_player.character->'spellcasting'->>'concentration','')
       IS DISTINCT FROM v_pending.spell_id THEN
    UPDATE gm_combat.pending_concentration_saves
       SET status='superseded',resolved_at=clock_timestamp()
     WHERE save_id=p_save_id;
    RETURN jsonb_build_object('status','stale','error_code','S02_CONCENTRATION_CHANGED');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM auth.uid()
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR gm_s02.character_roll_signature(v_player.character)
          IS DISTINCT FROM gm_s02.character_roll_signature(v_binding.approved_sheet) THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_APPROVED_SHEET_STALE');
  END IF;
  IF coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_CHARACTER_LEVEL_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  v_fighter_level:=gm_s02.fighter_action_surge_level_2014(v_binding.approved_sheet);
  IF v_fighter_level NOT BETWEEN 9 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_LEVEL_REQUIRED');
  END IF;
  v_max_uses:=gm_s02.fighter_indomitable_uses_2014(v_fighter_level);
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_state.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_COMBATANT_STALE');
  END IF;

  v_initial_result:=v_pending.result;
  v_success:=false;
  v_natural:=nullif(v_initial_result->>'natural','')::integer;
  v_total:=nullif(v_initial_result->>'total','')::integer;
  v_dice:=coalesce(v_initial_result->'dice','[]'::jsonb);
  v_mode:=CASE WHEN coalesce((v_initial_result->>'war_caster_advantage')::boolean,false)
    THEN 'advantage' ELSE coalesce(v_initial_result->>'mode','normal') END;
  v_new_uses:=NULL;

  IF p_use_indomitable THEN
    v_con:=nullif(v_binding.approved_sheet->'abilityScores'->>'con','')::integer;
    IF v_con IS NULL OR v_con NOT BETWEEN 3 AND 30 THEN
      RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_SAVE_SNAPSHOT_INVALID');
    END IF;
    v_modifier:=floor((v_con-10)::numeric/2)::integer;
    v_prof_bonus:=2+floor((v_level-1)::numeric/4)::integer;
    v_proficient:=gm_combat.has_constitution_save_proficiency_2014(v_binding.approved_sheet);
    v_save_bonus:=gm_combat.constitution_save_bonus_2014(v_binding.approved_sheet);
    SELECT * INTO v_resource FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable' FOR UPDATE;
    IF NOT FOUND THEN
      v_initial_uses:=coalesce(
        CASE WHEN coalesce(v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}','') ~ '^[0-9]{1,2}$'
          THEN (v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}')::integer END,
        v_max_uses
      );
      IF v_initial_uses NOT BETWEEN 0 AND v_max_uses THEN
        RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_RESOURCE_SNAPSHOT_INVALID');
      END IF;
      INSERT INTO gm_s02.class_feature_resources(room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision)
      VALUES(v_room.id,v_member,'fighter_indomitable',v_max_uses,v_initial_uses,'long_rest',v_binding.revision)
      ON CONFLICT(room_id,member_id,feature_key) DO NOTHING;
      SELECT * INTO v_resource FROM gm_s02.class_feature_resources
       WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable' FOR UPDATE;
    ELSE
      UPDATE gm_s02.class_feature_resources
         SET maximum_uses=v_max_uses,uses_remaining=least(uses_remaining,v_max_uses),
             reset_kind='long_rest',source_revision=v_binding.revision,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
      SELECT * INTO v_resource FROM gm_s02.class_feature_resources
       WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable' FOR UPDATE;
    END IF;
    IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
       OR v_resource.maximum_uses IS DISTINCT FROM v_max_uses
       OR v_resource.reset_kind IS DISTINCT FROM 'long_rest' OR v_resource.uses_remaining<1 THEN
      RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_NO_USES');
    END IF;

    v_natural:=1+floor(random()*20)::integer;
    IF v_mode IN ('advantage','disadvantage') THEN
      v_natural_b:=1+floor(random()*20)::integer;
      v_natural:=CASE WHEN v_mode='advantage' THEN greatest(v_natural,v_natural_b)
        ELSE least(v_natural,v_natural_b) END;
      v_dice:=jsonb_build_array(v_natural,v_natural_b);
    ELSE
      v_dice:=jsonb_build_array(v_natural);
    END IF;
    v_total:=v_natural+v_modifier+CASE WHEN v_proficient THEN v_prof_bonus ELSE 0 END+v_save_bonus;
    v_success:=v_total>=v_pending.save_dc;

    v_new_uses:=v_resource.uses_remaining-1;
    UPDATE gm_s02.class_feature_resources SET uses_remaining=v_new_uses,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
    v_character:=jsonb_set(v_player.character,'{classResources}',
      coalesce(v_player.character->'classResources','{}'::jsonb)||
        jsonb_build_object('fighter.indomitable',jsonb_build_object(
          'max',v_max_uses,'current',v_new_uses,'recharge','long_rest')),true);
    UPDATE public.dnd_players SET character=v_character
     WHERE id=v_member AND room_id=v_room.id;
    UPDATE gm_s02.bindings
       SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
         coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||
           jsonb_build_object('fighter.indomitable',jsonb_build_object(
             'max',v_max_uses,'current',v_new_uses,'recharge','long_rest')),true),
           approved_revision=revision
     WHERE room_id=v_room.id AND member_id=v_member
     RETURNING revision,approved_sheet INTO v_binding_revision,v_approved_sheet;
    IF v_approved_sheet IS NULL THEN
      RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_APPROVED_SHEET_SYNC_FAILED';
    END IF;
    UPDATE gm_s02.class_feature_resources SET source_revision=v_binding_revision
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
    UPDATE gm_combat.combatant_states SET
      sheet_snapshot=v_approved_sheet,source_revision=v_binding_revision,
      resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),'{fighter_indomitable}',
        jsonb_build_object('current',v_new_uses,'maximum',v_max_uses,
          'recharge','long_rest','last_spent_turn_id',NULL),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND encounter_id=v_encounter_id
       AND actor_id=v_member::text AND state_revision=v_state.state_revision;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_COMBATANT_SYNC_FAILED';
    END IF;
    v_indomitable_result:=jsonb_build_object(
      'feature_key','fighter_indomitable','ability','con',
      'original_total',v_initial_result->>'total','reroll_natural',v_natural,
      'reroll_dice',v_dice,'total',v_total,'save_dc',v_pending.save_dc,
      'success',v_success,'uses_spent',1,'uses_remaining',v_new_uses,
      'second_roll_is_final',true
    );
  ELSE
    SELECT uses_remaining INTO v_new_uses
      FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable'
     FOR UPDATE;
    IF NOT FOUND THEN
      v_new_uses:=coalesce(
        CASE WHEN coalesce(v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}','') ~ '^[0-9]{1,2}$'
          THEN (v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}')::integer END,
        v_max_uses
      );
    END IF;
    v_indomitable_result:=jsonb_build_object(
      'feature_key','fighter_indomitable','declined',true,
      'uses_spent',0,'uses_remaining',v_new_uses,'second_roll_is_final',false
    );
  END IF;

  v_result:=v_initial_result||jsonb_build_object(
    'status','resolved','natural',v_natural,'dice',v_dice,'total',v_total,
    'success',v_success,'concentration_now',CASE WHEN v_success THEN v_pending.spell_id ELSE '' END,
    'fighter_indomitable_reroll_available',false,
    'fighter_indomitable_decision',CASE WHEN p_use_indomitable THEN 'rerolled' ELSE 'accepted_failure' END,
    'fighter_indomitable',v_indomitable_result,
    'uses_spent',CASE WHEN p_use_indomitable THEN 1 ELSE 0 END,
    'uses_remaining',v_new_uses
  );
  IF NOT p_use_indomitable OR NOT v_success THEN
    PERFORM gm_combat.end_character_concentration_v1(
      v_room.id,v_encounter_id,v_member,v_pending.spell_id,'concentration_save_failed'
    );
  END IF;

  SELECT result INTO v_parent_result FROM gm_s02.receipts
   WHERE id=v_pending.receipt_id AND room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF v_parent_result IS NULL THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_PARENT_RECEIPT_MISSING';
  END IF;
  v_parent_result:=v_parent_result||jsonb_build_object(
    'status','resolved','natural',v_natural,'dice',v_dice,'total',v_total,
    'success',v_success,'concentration_now',CASE WHEN v_success THEN v_pending.spell_id ELSE '' END,
    'fighter_indomitable',v_indomitable_result,
    'fighter_indomitable_reroll_available',false
  );
  UPDATE gm_s02.receipts SET result=v_parent_result
   WHERE id=v_pending.receipt_id AND room_id=v_room.id AND member_id=v_member;

  UPDATE gm_combat.pending_concentration_saves
     SET status='resolved',result=v_result,resolved_at=clock_timestamp()
   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member;

  v_message:=format(
    'Yılmaz · Odaklanma Dayanıklılık kurtarışı · D20 [%s] · Toplam %s / ZN %s · %s · %s Yılmaz kullanımı harcandı',
    array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    v_total,v_pending.save_dc,
    CASE WHEN v_success THEN 'ODAKLANMA SÜRÜYOR' ELSE 'ODAKLANMA KIRILDI' END,
    CASE WHEN p_use_indomitable THEN '1' ELSE '0' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message,'party');

  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id
   RETURNING revision INTO v_encounter_revision;
  IF v_encounter_revision IS NULL THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_ENCOUNTER_UPDATE_FAILED';
  END IF;
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,v_operation_id,v_command_id,v_encounter_id,v_encounter.world_id,
    v_encounter.campaign_id,v_room.id,v_encounter_revision,1,
    'combat.spell.concentration_save_resolved',
    jsonb_build_object('save_id',p_save_id,'concentration_id',v_pending.concentration_id,
      'caster_member_id',v_member,'spell_id',v_pending.spell_id,
      'source_event_id',v_pending.source_event_id,'result',v_result),
    'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,v_encounter_id,v_encounter.world_id,v_encounter.campaign_id,
    v_room.id,v_encounter_revision,'combat.spell.concentration_save_resolved',
    jsonb_build_object('event_id',v_event_id,'encounter_id',v_encounter_id,
      'event_type','combat.spell.concentration_save_resolved','result',v_result),
    'pending'
  );

  INSERT INTO gm_s02.fighter_indomitable_concentration_receipts_2014(
    room_id,member_id,save_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_save_id,p_request_id,v_digest,v_result);

  RETURN v_result;
END;
$function$;
ALTER FUNCTION public.s02_fighter_indomitable_concentration_decide_v1(text,text,uuid,uuid,boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_indomitable_concentration_decide_v1(text,text,uuid,uuid,boolean) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_fighter_indomitable_concentration_decide_v1(text,text,uuid,uuid,boolean) TO authenticated;


NOTIFY pgrst,'reload schema';
COMMIT;

            THEN (v_player.character #>> '{classResources,fighter.indomitable,current}')::integer END,
          v_fighter_indomitable_uses
        );
      END IF;
      v_fighter_indomitable_remaining:=greatest(0,least(v_fighter_indomitable_uses,
        coalesce(v_fighter_indomitable_remaining,0)));
      v_fighter_indomitable_reroll_available:=v_fighter_indomitable_remaining>0;
    END IF;
  END IF;
  IF NOT v_success AND NOT v_diamond_soul_reroll_available AND NOT v_fighter_indomitable_reroll_available THEN
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_FAILURE_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=$old$
    'status',CASE WHEN v_diamond_soul_reroll_available THEN 'reroll_available' ELSE 'resolved' END,
$old$;
  v_new:=$new$
    'status',CASE WHEN v_diamond_soul_reroll_available OR v_fighter_indomitable_reroll_available THEN 'reroll_available' ELSE 'resolved' END,
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_STATUS_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=$old$
    'diamond_soul_reroll_available',v_diamond_soul_reroll_available,'dice',
$old$;
  v_new:=$new$
    'diamond_soul_reroll_available',v_diamond_soul_reroll_available,
    'fighter_indomitable_reroll_available',v_fighter_indomitable_reroll_available,
    'fighter_indomitable_uses_remaining',v_fighter_indomitable_remaining,'dice',
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_RESULT_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=$old$
    'concentration_now',CASE WHEN v_success OR v_diamond_soul_reroll_available
      THEN v_pending.spell_id ELSE '' END,
$old$;
  v_new:=$new$
    'concentration_now',CASE WHEN v_success OR v_diamond_soul_reroll_available OR v_fighter_indomitable_reroll_available
      THEN v_pending.spell_id ELSE '' END,
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_MARKER_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=$old$
    v_total,CASE WHEN v_diamond_soul_reroll_available THEN 'ELMAS RUH SEÇİMİ BEKLENİYOR'
      WHEN v_success THEN 'ODAKLANMA SÜRÜYOR' ELSE 'ODAKLANMA KIRILDI' END
$old$;
  v_new:=$new$
    v_total,CASE WHEN v_diamond_soul_reroll_available THEN 'ELMAS RUH SEÇİMİ BEKLENİYOR'
      WHEN v_fighter_indomitable_reroll_available THEN 'YILMAZ SEÇİMİ BEKLENİYOR'
      WHEN v_success THEN 'ODAKLANMA SÜRÜYOR' ELSE 'ODAKLANMA KIRILDI' END
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_MESSAGE_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new); EXECUTE v_definition;
END;
$patch_fighter_indomitable_concentration_roll_2014$;


CREATE TABLE gm_s02.fighter_indomitable_concentration_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  save_id uuid NOT NULL REFERENCES gm_combat.pending_concentration_saves(save_id) ON DELETE RESTRICT,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id), UNIQUE(room_id,member_id,save_id)
);
ALTER TABLE gm_s02.fighter_indomitable_concentration_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_indomitable_concentration_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_indomitable_concentration_receipts_2014 FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION public.s02_fighter_indomitable_concentration_decide_v1(
  p_code text,p_invite text,p_save_id uuid,p_request_id uuid,p_use_indomitable boolean
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_encounter_id uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_pending gm_combat.pending_concentration_saves%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_parent_result jsonb;
  v_initial_result jsonb;
  v_result jsonb;
  v_indomitable_result jsonb;
  v_character jsonb;
  v_approved_sheet jsonb;
  v_indomitable_state jsonb;
  v_digest text;
  v_existing_digest text;
  v_level integer;
  v_fighter_level integer;
  v_max_uses integer;
  v_con integer;
  v_modifier integer;
  v_prof_bonus integer;
  v_save_bonus integer;
  v_binding_revision bigint;
  v_proficient boolean;
  v_mode text;
  v_natural integer;
  v_natural_b integer;
  v_dice jsonb;
  v_total integer;
  v_success boolean:=false;
  v_initial_uses integer;
  v_new_uses integer;
  v_new_state_revision bigint;
  v_encounter_revision bigint;
  v_message text;
  v_event_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_save_id IS NULL OR p_request_id IS NULL OR p_use_indomitable IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_INPUT_INVALID');
  END IF;

  SELECT * INTO v_room FROM public.dnd_rooms
   WHERE room_code=upper(btrim(p_code)) AND invite_key=btrim(coalesce(p_invite,''))
   FOR SHARE;
  IF v_room.id IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_ROOM_INVALID');
  END IF;
  v_member:=gm_s02.member(v_room.id);
  IF v_member IS NULL OR gm_s02.uid() IS DISTINCT FROM auth.uid() THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_PLAYER_BINDING_INVALID');
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(
    'fighter-indomitable-concentration:'||v_room.id::text||':'||p_save_id::text,0));
  v_digest:='sha256:'||encode(sha256(convert_to(
    p_save_id::text||':'||p_use_indomitable::text||':fighter_indomitable_concentration_2014','UTF8')),'hex');
  -- The private decision ledger makes retries safe and permits only one decision
  -- for a failed concentration save, even when the client uses another request ID.
  IF EXISTS (
    SELECT 1 FROM gm_s02.fighter_indomitable_concentration_receipts_2014
     WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
  ) THEN
    SELECT result,request_digest INTO v_result,v_existing_digest
      FROM gm_s02.fighter_indomitable_concentration_receipts_2014
     WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id;
    IF v_existing_digest IS DISTINCT FROM v_digest THEN
      RETURN jsonb_build_object('status','conflict','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_result||jsonb_build_object('idempotent_replay',true);
  END IF;
  SELECT result INTO v_result
    FROM gm_s02.fighter_indomitable_concentration_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND save_id=p_save_id;
  IF FOUND THEN
    RETURN v_result||jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT encounter_id INTO v_encounter_id
    FROM gm_combat.pending_concentration_saves
   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member;
  IF v_encounter_id IS NULL THEN
    RETURN jsonb_build_object('status','not_found','error_code','S02_CONCENTRATION_SAVE_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id AND status='active'
     AND initiative_state->>'status'='active' FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','stale','error_code','S02_CONCENTRATION_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_pending FROM gm_combat.pending_concentration_saves
   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_pending.status<>'reroll_available'
     OR v_pending.result->>'status'<>'reroll_available'
     OR v_pending.result->>'success'<>'false'
     OR v_pending.result->>'fighter_indomitable_reroll_available' IS DISTINCT FROM 'true'
     OR v_pending.receipt_id IS NULL THEN
    RETURN jsonb_build_object('status','stale','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_DECISION_NOT_PENDING');
  END IF;

  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF NOT FOUND OR coalesce(v_player.character->'spellcasting'->>'concentration','')
       IS DISTINCT FROM v_pending.spell_id THEN
    UPDATE gm_combat.pending_concentration_saves
       SET status='superseded',resolved_at=clock_timestamp()
     WHERE save_id=p_save_id;
    RETURN jsonb_build_object('status','stale','error_code','S02_CONCENTRATION_CHANGED');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM auth.uid()
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR gm_s02.character_roll_signature(v_player.character)
          IS DISTINCT FROM gm_s02.character_roll_signature(v_binding.approved_sheet) THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_APPROVED_SHEET_STALE');
  END IF;
  IF coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_CHARACTER_LEVEL_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  v_fighter_level:=gm_s02.fighter_action_surge_level_2014(v_binding.approved_sheet);
  IF v_fighter_level NOT BETWEEN 9 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_LEVEL_REQUIRED');
  END IF;
  v_max_uses:=gm_s02.fighter_indomitable_uses_2014(v_fighter_level);
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_state.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_COMBATANT_STALE');
  END IF;

  v_initial_result:=v_pending.result;
  v_success:=false;
  v_natural:=nullif(v_initial_result->>'natural','')::integer;
  v_total:=nullif(v_initial_result->>'total','')::integer;
  v_dice:=coalesce(v_initial_result->'dice','[]'::jsonb);
  v_mode:=CASE WHEN coalesce((v_initial_result->>'war_caster_advantage')::boolean,false)
    THEN 'advantage' ELSE coalesce(v_initial_result->>'mode','normal') END;
  v_new_uses:=NULL;

  IF p_use_indomitable THEN
    v_con:=nullif(v_binding.approved_sheet->'abilityScores'->>'con','')::integer;
    IF v_con IS NULL OR v_con NOT BETWEEN 3 AND 30 THEN
      RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_SAVE_SNAPSHOT_INVALID');
    END IF;
    v_modifier:=floor((v_con-10)::numeric/2)::integer;
    v_prof_bonus:=2+floor((v_level-1)::numeric/4)::integer;
    v_proficient:=gm_combat.has_constitution_save_proficiency_2014(v_binding.approved_sheet);
    v_save_bonus:=gm_combat.constitution_save_bonus_2014(v_binding.approved_sheet);
    SELECT * INTO v_resource FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable' FOR UPDATE;
    IF NOT FOUND THEN
      v_initial_uses:=coalesce(
        CASE WHEN coalesce(v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}','') ~ '^[0-9]{1,2}$'
          THEN (v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}')::integer END,
        v_max_uses
      );
      IF v_initial_uses NOT BETWEEN 0 AND v_max_uses THEN
        RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_RESOURCE_SNAPSHOT_INVALID');
      END IF;
      INSERT INTO gm_s02.class_feature_resources(room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision)
      VALUES(v_room.id,v_member,'fighter_indomitable',v_max_uses,v_initial_uses,'long_rest',v_binding.revision)
      ON CONFLICT(room_id,member_id,feature_key) DO NOTHING;
      SELECT * INTO v_resource FROM gm_s02.class_feature_resources
       WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable' FOR UPDATE;
    ELSE
      UPDATE gm_s02.class_feature_resources
         SET maximum_uses=v_max_uses,uses_remaining=least(uses_remaining,v_max_uses),
             reset_kind='long_rest',source_revision=v_binding.revision,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
      SELECT * INTO v_resource FROM gm_s02.class_feature_resources
       WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable' FOR UPDATE;
    END IF;
    IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
       OR v_resource.maximum_uses IS DISTINCT FROM v_max_uses
       OR v_resource.reset_kind IS DISTINCT FROM 'long_rest' OR v_resource.uses_remaining<1 THEN
      RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_NO_USES');
    END IF;

    v_natural:=1+floor(random()*20)::integer;
    IF v_mode IN ('advantage','disadvantage') THEN
      v_natural_b:=1+floor(random()*20)::integer;
      v_natural:=CASE WHEN v_mode='advantage' THEN greatest(v_natural,v_natural_b)
        ELSE least(v_natural,v_natural_b) END;
      v_dice:=jsonb_build_array(v_natural,v_natural_b);
    ELSE
      v_dice:=jsonb_build_array(v_natural);
    END IF;
    v_total:=v_natural+v_modifier+CASE WHEN v_proficient THEN v_prof_bonus ELSE 0 END+v_save_bonus;
    v_success:=v_total>=v_pending.save_dc;

    v_new_uses:=v_resource.uses_remaining-1;
    UPDATE gm_s02.class_feature_resources SET uses_remaining=v_new_uses,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
    v_character:=jsonb_set(v_player.character,'{classResources}',
      coalesce(v_player.character->'classResources','{}'::jsonb)||
        jsonb_build_object('fighter.indomitable',jsonb_build_object(
          'max',v_max_uses,'current',v_new_uses,'recharge','long_rest')),true);
    UPDATE public.dnd_players SET character=v_character
     WHERE id=v_member AND room_id=v_room.id;
    UPDATE gm_s02.bindings
       SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
         coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||
           jsonb_build_object('fighter.indomitable',jsonb_build_object(
             'max',v_max_uses,'current',v_new_uses,'recharge','long_rest')),true),
           approved_revision=revision
     WHERE room_id=v_room.id AND member_id=v_member
     RETURNING revision,approved_sheet INTO v_binding_revision,v_approved_sheet;
    IF v_approved_sheet IS NULL THEN
      RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_APPROVED_SHEET_SYNC_FAILED';
    END IF;
    UPDATE gm_s02.class_feature_resources SET source_revision=v_binding_revision
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
    UPDATE gm_combat.combatant_states SET
      sheet_snapshot=v_approved_sheet,source_revision=v_binding_revision,
      resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),'{fighter_indomitable}',
        jsonb_build_object('current',v_new_uses,'maximum',v_max_uses,
          'recharge','long_rest','last_spent_turn_id',NULL),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND encounter_id=v_encounter_id
       AND actor_id=v_member::text AND state_revision=v_state.state_revision;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_COMBATANT_SYNC_FAILED';
    END IF;
    v_indomitable_result:=jsonb_build_object(
      'feature_key','fighter_indomitable','ability','con',
      'original_total',v_initial_result->>'total','reroll_natural',v_natural,
      'reroll_dice',v_dice,'total',v_total,'save_dc',v_pending.save_dc,
      'success',v_success,'uses_spent',1,'uses_remaining',v_new_uses,
      'second_roll_is_final',true
    );
  ELSE
    SELECT uses_remaining INTO v_new_uses
      FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable'
     FOR UPDATE;
    IF NOT FOUND THEN
      v_new_uses:=coalesce(
        CASE WHEN coalesce(v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}','') ~ '^[0-9]{1,2}$'
          THEN (v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}')::integer END,
        v_max_uses
      );
    END IF;
    v_indomitable_result:=jsonb_build_object(
      'feature_key','fighter_indomitable','declined',true,
      'uses_spent',0,'uses_remaining',v_new_uses,'second_roll_is_final',false
    );
  END IF;

  v_result:=v_initial_result||jsonb_build_object(
    'status','resolved','natural',v_natural,'dice',v_dice,'total',v_total,
    'success',v_success,'concentration_now',CASE WHEN v_success THEN v_pending.spell_id ELSE '' END,
    'fighter_indomitable_reroll_available',false,
    'fighter_indomitable_decision',CASE WHEN p_use_indomitable THEN 'rerolled' ELSE 'accepted_failure' END,
    'fighter_indomitable',v_indomitable_result,
    'uses_spent',CASE WHEN p_use_indomitable THEN 1 ELSE 0 END,
    'uses_remaining',v_new_uses
  );
  IF NOT p_use_indomitable OR NOT v_success THEN
    PERFORM gm_combat.end_character_concentration_v1(
      v_room.id,v_encounter_id,v_member,v_pending.spell_id,'concentration_save_failed'
    );
  END IF;

  SELECT result INTO v_parent_result FROM gm_s02.receipts
   WHERE id=v_pending.receipt_id AND room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF v_parent_result IS NULL THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_PARENT_RECEIPT_MISSING';
  END IF;
  v_parent_result:=v_parent_result||jsonb_build_object(
    'status','resolved','natural',v_natural,'dice',v_dice,'total',v_total,
    'success',v_success,'concentration_now',CASE WHEN v_success THEN v_pending.spell_id ELSE '' END,
    'fighter_indomitable',v_indomitable_result,
    'fighter_indomitable_reroll_available',false
  );
  UPDATE gm_s02.receipts SET result=v_parent_result
   WHERE id=v_pending.receipt_id AND room_id=v_room.id AND member_id=v_member;

  UPDATE gm_combat.pending_concentration_saves
     SET status='resolved',result=v_result,resolved_at=clock_timestamp()
   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member;

  v_message:=format(
    'Yılmaz · Odaklanma Dayanıklılık kurtarışı · D20 [%s] · Toplam %s / ZN %s · %s · %s Yılmaz kullanımı harcandı',
    array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    v_total,v_pending.save_dc,
    CASE WHEN v_success THEN 'ODAKLANMA SÜRÜYOR' ELSE 'ODAKLANMA KIRILDI' END,
    CASE WHEN p_use_indomitable THEN '1' ELSE '0' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message,'party');

  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id
   RETURNING revision INTO v_encounter_revision;
  IF v_encounter_revision IS NULL THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_ENCOUNTER_UPDATE_FAILED';
  END IF;
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,v_operation_id,v_command_id,v_encounter_id,v_encounter.world_id,
    v_encounter.campaign_id,v_room.id,v_encounter_revision,1,
    'combat.spell.concentration_save_resolved',
    jsonb_build_object('save_id',p_save_id,'concentration_id',v_pending.concentration_id,
      'caster_member_id',v_member,'spell_id',v_pending.spell_id,
      'source_event_id',v_pending.source_event_id,'result',v_result),
    'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,v_encounter_id,v_encounter.world_id,v_encounter.campaign_id,
    v_room.id,v_encounter_revision,'combat.spell.concentration_save_resolved',
    jsonb_build_object('event_id',v_event_id,'encounter_id',v_encounter_id,
      'event_type','combat.spell.concentration_save_resolved','result',v_result),
    'pending'
  );

  INSERT INTO gm_s02.fighter_indomitable_concentration_receipts_2014(
    room_id,member_id,save_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_save_id,p_request_id,v_digest,v_result);

  RETURN v_result;
END;
$function$;
ALTER FUNCTION public.s02_fighter_indomitable_concentration_decide_v1(text,text,uuid,uuid,boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_indomitable_concentration_decide_v1(text,text,uuid,uuid,boolean) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_fighter_indomitable_concentration_decide_v1(text,text,uuid,uuid,boolean) TO authenticated;


NOTIFY pgrst,'reload schema';
COMMIT;

            THEN (v_player.character #>> '{classResources,fighter.indomitable,current}')::integer END,
          v_fighter_indomitable_uses
        );
      END IF;
      v_fighter_indomitable_remaining:=greatest(0,least(v_fighter_indomitable_uses,
        coalesce(v_fighter_indomitable_remaining,0)));
      v_fighter_indomitable_reroll_available:=v_fighter_indomitable_remaining>0;
    END IF;
  END IF;
  IF NOT v_success AND NOT v_diamond_soul_reroll_available AND NOT v_fighter_indomitable_reroll_available THEN
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_FAILURE_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=$old$
    'status',CASE WHEN v_diamond_soul_reroll_available THEN 'reroll_available' ELSE 'resolved' END,
$old$;
  v_new:=$new$
    'status',CASE WHEN v_diamond_soul_reroll_available OR v_fighter_indomitable_reroll_available THEN 'reroll_available' ELSE 'resolved' END,
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_STATUS_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=$old$
    'diamond_soul_reroll_available',v_diamond_soul_reroll_available,'dice',
$old$;
  v_new:=$new$
    'diamond_soul_reroll_available',v_diamond_soul_reroll_available,
    'fighter_indomitable_reroll_available',v_fighter_indomitable_reroll_available,
    'fighter_indomitable_uses_remaining',v_fighter_indomitable_remaining,'dice',
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_RESULT_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=$old$
    'concentration_now',CASE WHEN v_success OR v_diamond_soul_reroll_available
      THEN v_pending.spell_id ELSE '' END,
$old$;
  v_new:=$new$
    'concentration_now',CASE WHEN v_success OR v_diamond_soul_reroll_available OR v_fighter_indomitable_reroll_available
      THEN v_pending.spell_id ELSE '' END,
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_MARKER_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=$old$
    v_total,CASE WHEN v_diamond_soul_reroll_available THEN 'ELMAS RUH SEÇİMİ BEKLENİYOR'
      WHEN v_success THEN 'ODAKLANMA SÜRÜYOR' ELSE 'ODAKLANMA KIRILDI' END
$old$;
  v_new:=$new$
    v_total,CASE WHEN v_diamond_soul_reroll_available THEN 'ELMAS RUH SEÇİMİ BEKLENİYOR'
      WHEN v_fighter_indomitable_reroll_available THEN 'YILMAZ SEÇİMİ BEKLENİYOR'
      WHEN v_success THEN 'ODAKLANMA SÜRÜYOR' ELSE 'ODAKLANMA KIRILDI' END
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_MESSAGE_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new); EXECUTE v_definition;
END;
$patch_fighter_indomitable_concentration_roll_2014$;


CREATE TABLE gm_s02.fighter_indomitable_concentration_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  save_id uuid NOT NULL REFERENCES gm_combat.pending_concentration_saves(save_id) ON DELETE RESTRICT,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id), UNIQUE(room_id,member_id,save_id)
);
ALTER TABLE gm_s02.fighter_indomitable_concentration_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_indomitable_concentration_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_indomitable_concentration_receipts_2014 FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION public.s02_fighter_indomitable_concentration_decide_v1(
  p_code text,p_invite text,p_save_id uuid,p_request_id uuid,p_use_indomitable boolean
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_encounter_id uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_pending gm_combat.pending_concentration_saves%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_parent_result jsonb;
  v_initial_result jsonb;
  v_result jsonb;
  v_indomitable_result jsonb;
  v_character jsonb;
  v_approved_sheet jsonb;
  v_indomitable_state jsonb;
  v_digest text;
  v_existing_digest text;
  v_level integer;
  v_fighter_level integer;
  v_max_uses integer;
  v_con integer;
  v_modifier integer;
  v_prof_bonus integer;
  v_save_bonus integer;
  v_binding_revision bigint;
  v_proficient boolean;
  v_mode text;
  v_natural integer;
  v_natural_b integer;
  v_dice jsonb;
  v_total integer;
  v_success boolean:=false;
  v_initial_uses integer;
  v_new_uses integer;
  v_new_state_revision bigint;
  v_encounter_revision bigint;
  v_message text;
  v_event_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_save_id IS NULL OR p_request_id IS NULL OR p_use_indomitable IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_INPUT_INVALID');
  END IF;

  SELECT * INTO v_room FROM public.dnd_rooms
   WHERE room_code=upper(btrim(p_code)) AND invite_key=btrim(coalesce(p_invite,''))
   FOR SHARE;
  IF v_room.id IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_ROOM_INVALID');
  END IF;
  v_member:=gm_s02.member(v_room.id);
  IF v_member IS NULL OR gm_s02.uid() IS DISTINCT FROM auth.uid() THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_PLAYER_BINDING_INVALID');
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(
    'fighter-indomitable-concentration:'||v_room.id::text||':'||p_save_id::text,0));
  v_digest:='sha256:'||encode(sha256(convert_to(
    p_save_id::text||':'||p_use_indomitable::text||':fighter_indomitable_concentration_2014','UTF8')),'hex');
  -- The private decision ledger makes retries safe and permits only one decision
  -- for a failed concentration save, even when the client uses another request ID.
  IF EXISTS (
    SELECT 1 FROM gm_s02.fighter_indomitable_concentration_receipts_2014
     WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
  ) THEN
    SELECT result,request_digest INTO v_result,v_existing_digest
      FROM gm_s02.fighter_indomitable_concentration_receipts_2014
     WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id;
    IF v_existing_digest IS DISTINCT FROM v_digest THEN
      RETURN jsonb_build_object('status','conflict','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_result||jsonb_build_object('idempotent_replay',true);
  END IF;
  SELECT result INTO v_result
    FROM gm_s02.fighter_indomitable_concentration_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND save_id=p_save_id;
  IF FOUND THEN
    RETURN v_result||jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT encounter_id INTO v_encounter_id
    FROM gm_combat.pending_concentration_saves
   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member;
  IF v_encounter_id IS NULL THEN
    RETURN jsonb_build_object('status','not_found','error_code','S02_CONCENTRATION_SAVE_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id AND status='active'
     AND initiative_state->>'status'='active' FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','stale','error_code','S02_CONCENTRATION_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_pending FROM gm_combat.pending_concentration_saves
   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_pending.status<>'reroll_available'
     OR v_pending.result->>'status'<>'reroll_available'
     OR v_pending.result->>'success'<>'false'
     OR v_pending.result->>'fighter_indomitable_reroll_available' IS DISTINCT FROM 'true'
     OR v_pending.receipt_id IS NULL THEN
    RETURN jsonb_build_object('status','stale','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_DECISION_NOT_PENDING');
  END IF;

  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF NOT FOUND OR coalesce(v_player.character->'spellcasting'->>'concentration','')
       IS DISTINCT FROM v_pending.spell_id THEN
    UPDATE gm_combat.pending_concentration_saves
       SET status='superseded',resolved_at=clock_timestamp()
     WHERE save_id=p_save_id;
    RETURN jsonb_build_object('status','stale','error_code','S02_CONCENTRATION_CHANGED');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM auth.uid()
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR gm_s02.character_roll_signature(v_player.character)
          IS DISTINCT FROM gm_s02.character_roll_signature(v_binding.approved_sheet) THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_APPROVED_SHEET_STALE');
  END IF;
  IF coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_CHARACTER_LEVEL_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  v_fighter_level:=gm_s02.fighter_action_surge_level_2014(v_binding.approved_sheet);
  IF v_fighter_level NOT BETWEEN 9 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_LEVEL_REQUIRED');
  END IF;
  v_max_uses:=gm_s02.fighter_indomitable_uses_2014(v_fighter_level);
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_state.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_COMBATANT_STALE');
  END IF;

  v_initial_result:=v_pending.result;
  v_success:=false;
  v_natural:=nullif(v_initial_result->>'natural','')::integer;
  v_total:=nullif(v_initial_result->>'total','')::integer;
  v_dice:=coalesce(v_initial_result->'dice','[]'::jsonb);
  v_mode:=CASE WHEN coalesce((v_initial_result->>'war_caster_advantage')::boolean,false)
    THEN 'advantage' ELSE coalesce(v_initial_result->>'mode','normal') END;
  v_new_uses:=NULL;

  IF p_use_indomitable THEN
    v_con:=nullif(v_binding.approved_sheet->'abilityScores'->>'con','')::integer;
    IF v_con IS NULL OR v_con NOT BETWEEN 3 AND 30 THEN
      RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_SAVE_SNAPSHOT_INVALID');
    END IF;
    v_modifier:=floor((v_con-10)::numeric/2)::integer;
    v_prof_bonus:=2+floor((v_level-1)::numeric/4)::integer;
    v_proficient:=gm_combat.has_constitution_save_proficiency_2014(v_binding.approved_sheet);
    v_save_bonus:=gm_combat.constitution_save_bonus_2014(v_binding.approved_sheet);
    SELECT * INTO v_resource FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable' FOR UPDATE;
    IF NOT FOUND THEN
      v_initial_uses:=coalesce(
        CASE WHEN coalesce(v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}','') ~ '^[0-9]{1,2}$'
          THEN (v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}')::integer END,
        v_max_uses
      );
      IF v_initial_uses NOT BETWEEN 0 AND v_max_uses THEN
        RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_RESOURCE_SNAPSHOT_INVALID');
      END IF;
      INSERT INTO gm_s02.class_feature_resources(room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision)
      VALUES(v_room.id,v_member,'fighter_indomitable',v_max_uses,v_initial_uses,'long_rest',v_binding.revision)
      ON CONFLICT(room_id,member_id,feature_key) DO NOTHING;
      SELECT * INTO v_resource FROM gm_s02.class_feature_resources
       WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable' FOR UPDATE;
    ELSE
      UPDATE gm_s02.class_feature_resources
         SET maximum_uses=v_max_uses,uses_remaining=least(uses_remaining,v_max_uses),
             reset_kind='long_rest',source_revision=v_binding.revision,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
      SELECT * INTO v_resource FROM gm_s02.class_feature_resources
       WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable' FOR UPDATE;
    END IF;
    IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
       OR v_resource.maximum_uses IS DISTINCT FROM v_max_uses
       OR v_resource.reset_kind IS DISTINCT FROM 'long_rest' OR v_resource.uses_remaining<1 THEN
      RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_NO_USES');
    END IF;

    v_natural:=1+floor(random()*20)::integer;
    IF v_mode IN ('advantage','disadvantage') THEN
      v_natural_b:=1+floor(random()*20)::integer;
      v_natural:=CASE WHEN v_mode='advantage' THEN greatest(v_natural,v_natural_b)
        ELSE least(v_natural,v_natural_b) END;
      v_dice:=jsonb_build_array(v_natural,v_natural_b);
    ELSE
      v_dice:=jsonb_build_array(v_natural);
    END IF;
    v_total:=v_natural+v_modifier+CASE WHEN v_proficient THEN v_prof_bonus ELSE 0 END+v_save_bonus;
    v_success:=v_total>=v_pending.save_dc;

    v_new_uses:=v_resource.uses_remaining-1;
    UPDATE gm_s02.class_feature_resources SET uses_remaining=v_new_uses,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
    v_character:=jsonb_set(v_player.character,'{classResources}',
      coalesce(v_player.character->'classResources','{}'::jsonb)||
        jsonb_build_object('fighter.indomitable',jsonb_build_object(
          'max',v_max_uses,'current',v_new_uses,'recharge','long_rest')),true);
    UPDATE public.dnd_players SET character=v_character
     WHERE id=v_member AND room_id=v_room.id;
    UPDATE gm_s02.bindings
       SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
         coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||
           jsonb_build_object('fighter.indomitable',jsonb_build_object(
             'max',v_max_uses,'current',v_new_uses,'recharge','long_rest')),true),
           approved_revision=revision
     WHERE room_id=v_room.id AND member_id=v_member
     RETURNING revision,approved_sheet INTO v_binding_revision,v_approved_sheet;
    IF v_approved_sheet IS NULL THEN
      RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_APPROVED_SHEET_SYNC_FAILED';
    END IF;
    UPDATE gm_s02.class_feature_resources SET source_revision=v_binding_revision
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
    UPDATE gm_combat.combatant_states SET
      sheet_snapshot=v_approved_sheet,source_revision=v_binding_revision,
      resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),'{fighter_indomitable}',
        jsonb_build_object('current',v_new_uses,'maximum',v_max_uses,
          'recharge','long_rest','last_spent_turn_id',NULL),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND encounter_id=v_encounter_id
       AND actor_id=v_member::text AND state_revision=v_state.state_revision;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_COMBATANT_SYNC_FAILED';
    END IF;
    v_indomitable_result:=jsonb_build_object(
      'feature_key','fighter_indomitable','ability','con',
      'original_total',v_initial_result->>'total','reroll_natural',v_natural,
      'reroll_dice',v_dice,'total',v_total,'save_dc',v_pending.save_dc,
      'success',v_success,'uses_spent',1,'uses_remaining',v_new_uses,
      'second_roll_is_final',true
    );
  ELSE
    SELECT uses_remaining INTO v_new_uses
      FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable'
     FOR UPDATE;
    IF NOT FOUND THEN
      v_new_uses:=coalesce(
        CASE WHEN coalesce(v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}','') ~ '^[0-9]{1,2}$'
          THEN (v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}')::integer END,
        v_max_uses
      );
    END IF;
    v_indomitable_result:=jsonb_build_object(
      'feature_key','fighter_indomitable','declined',true,
      'uses_spent',0,'uses_remaining',v_new_uses,'second_roll_is_final',false
    );
  END IF;

  v_result:=v_initial_result||jsonb_build_object(
    'status','resolved','natural',v_natural,'dice',v_dice,'total',v_total,
    'success',v_success,'concentration_now',CASE WHEN v_success THEN v_pending.spell_id ELSE '' END,
    'fighter_indomitable_reroll_available',false,
    'fighter_indomitable_decision',CASE WHEN p_use_indomitable THEN 'rerolled' ELSE 'accepted_failure' END,
    'fighter_indomitable',v_indomitable_result,
    'uses_spent',CASE WHEN p_use_indomitable THEN 1 ELSE 0 END,
    'uses_remaining',v_new_uses
  );
  IF NOT p_use_indomitable OR NOT v_success THEN
    PERFORM gm_combat.end_character_concentration_v1(
      v_room.id,v_encounter_id,v_member,v_pending.spell_id,'concentration_save_failed'
    );
  END IF;

  SELECT result INTO v_parent_result FROM gm_s02.receipts
   WHERE id=v_pending.receipt_id AND room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF v_parent_result IS NULL THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_PARENT_RECEIPT_MISSING';
  END IF;
  v_parent_result:=v_parent_result||jsonb_build_object(
    'status','resolved','natural',v_natural,'dice',v_dice,'total',v_total,
    'success',v_success,'concentration_now',CASE WHEN v_success THEN v_pending.spell_id ELSE '' END,
    'fighter_indomitable',v_indomitable_result,
    'fighter_indomitable_reroll_available',false
  );
  UPDATE gm_s02.receipts SET result=v_parent_result
   WHERE id=v_pending.receipt_id AND room_id=v_room.id AND member_id=v_member;

  UPDATE gm_combat.pending_concentration_saves
     SET status='resolved',result=v_result,resolved_at=clock_timestamp()
   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member;

  v_message:=format(
    'Yılmaz · Odaklanma Dayanıklılık kurtarışı · D20 [%s] · Toplam %s / ZN %s · %s · %s Yılmaz kullanımı harcandı',
    array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    v_total,v_pending.save_dc,
    CASE WHEN v_success THEN 'ODAKLANMA SÜRÜYOR' ELSE 'ODAKLANMA KIRILDI' END,
    CASE WHEN p_use_indomitable THEN '1' ELSE '0' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message,'party');

  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id
   RETURNING revision INTO v_encounter_revision;
  IF v_encounter_revision IS NULL THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_ENCOUNTER_UPDATE_FAILED';
  END IF;
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,v_operation_id,v_command_id,v_encounter_id,v_encounter.world_id,
    v_encounter.campaign_id,v_room.id,v_encounter_revision,1,
    'combat.spell.concentration_save_resolved',
    jsonb_build_object('save_id',p_save_id,'concentration_id',v_pending.concentration_id,
      'caster_member_id',v_member,'spell_id',v_pending.spell_id,
      'source_event_id',v_pending.source_event_id,'result',v_result),
    'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,v_encounter_id,v_encounter.world_id,v_encounter.campaign_id,
    v_room.id,v_encounter_revision,'combat.spell.concentration_save_resolved',
    jsonb_build_object('event_id',v_event_id,'encounter_id',v_encounter_id,
      'event_type','combat.spell.concentration_save_resolved','result',v_result),
    'pending'
  );

  INSERT INTO gm_s02.fighter_indomitable_concentration_receipts_2014(
    room_id,member_id,save_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_save_id,p_request_id,v_digest,v_result);

  RETURN v_result;
END;
$function$;
ALTER FUNCTION public.s02_fighter_indomitable_concentration_decide_v1(text,text,uuid,uuid,boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_indomitable_concentration_decide_v1(text,text,uuid,uuid,boolean) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_fighter_indomitable_concentration_decide_v1(text,text,uuid,uuid,boolean) TO authenticated;


NOTIFY pgrst,'reload schema';
COMMIT;

            THEN (v_player.character #>> '{classResources,fighter.indomitable,current}')::integer END,
          v_fighter_indomitable_uses
        );
      END IF;
      v_fighter_indomitable_remaining:=greatest(0,least(v_fighter_indomitable_uses,
        coalesce(v_fighter_indomitable_remaining,0)));
      v_fighter_indomitable_reroll_available:=v_fighter_indomitable_remaining>0;
    END IF;
  END IF;
  IF NOT v_success AND NOT v_diamond_soul_reroll_available AND NOT v_fighter_indomitable_reroll_available THEN
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_FAILURE_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=$old$
    'status',CASE WHEN v_diamond_soul_reroll_available THEN 'reroll_available' ELSE 'resolved' END,
$old$;
  v_new:=$new$
    'status',CASE WHEN v_diamond_soul_reroll_available OR v_fighter_indomitable_reroll_available THEN 'reroll_available' ELSE 'resolved' END,
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_STATUS_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=$old$
    'diamond_soul_reroll_available',v_diamond_soul_reroll_available,'dice',
$old$;
  v_new:=$new$
    'diamond_soul_reroll_available',v_diamond_soul_reroll_available,
    'fighter_indomitable_reroll_available',v_fighter_indomitable_reroll_available,
    'fighter_indomitable_uses_remaining',v_fighter_indomitable_remaining,'dice',
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_RESULT_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=$old$
    'concentration_now',CASE WHEN v_success OR v_diamond_soul_reroll_available
      THEN v_pending.spell_id ELSE '' END,
$old$;
  v_new:=$new$
    'concentration_now',CASE WHEN v_success OR v_diamond_soul_reroll_available OR v_fighter_indomitable_reroll_available
      THEN v_pending.spell_id ELSE '' END,
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_MARKER_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=$old$
    v_total,CASE WHEN v_diamond_soul_reroll_available THEN 'ELMAS RUH SEÇİMİ BEKLENİYOR'
      WHEN v_success THEN 'ODAKLANMA SÜRÜYOR' ELSE 'ODAKLANMA KIRILDI' END
$old$;
  v_new:=$new$
    v_total,CASE WHEN v_diamond_soul_reroll_available THEN 'ELMAS RUH SEÇİMİ BEKLENİYOR'
      WHEN v_fighter_indomitable_reroll_available THEN 'YILMAZ SEÇİMİ BEKLENİYOR'
      WHEN v_success THEN 'ODAKLANMA SÜRÜYOR' ELSE 'ODAKLANMA KIRILDI' END
$new$;
  IF position(v_old IN v_definition)=0 THEN RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_MESSAGE_ANCHOR_MISSING'; END IF;
  v_definition:=replace(v_definition,v_old,v_new); EXECUTE v_definition;
END;
$patch_fighter_indomitable_concentration_roll_2014$;


CREATE TABLE gm_s02.fighter_indomitable_concentration_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  save_id uuid NOT NULL REFERENCES gm_combat.pending_concentration_saves(save_id) ON DELETE RESTRICT,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id), UNIQUE(room_id,member_id,save_id)
);
ALTER TABLE gm_s02.fighter_indomitable_concentration_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.fighter_indomitable_concentration_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.fighter_indomitable_concentration_receipts_2014 FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION public.s02_fighter_indomitable_concentration_decide_v1(
  p_code text,p_invite text,p_save_id uuid,p_request_id uuid,p_use_indomitable boolean
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_encounter_id uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_pending gm_combat.pending_concentration_saves%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_parent_result jsonb;
  v_initial_result jsonb;
  v_result jsonb;
  v_indomitable_result jsonb;
  v_character jsonb;
  v_approved_sheet jsonb;
  v_indomitable_state jsonb;
  v_digest text;
  v_existing_digest text;
  v_level integer;
  v_fighter_level integer;
  v_max_uses integer;
  v_con integer;
  v_modifier integer;
  v_prof_bonus integer;
  v_save_bonus integer;
  v_binding_revision bigint;
  v_proficient boolean;
  v_mode text;
  v_natural integer;
  v_natural_b integer;
  v_dice jsonb;
  v_total integer;
  v_success boolean:=false;
  v_initial_uses integer;
  v_new_uses integer;
  v_new_state_revision bigint;
  v_encounter_revision bigint;
  v_message text;
  v_event_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_save_id IS NULL OR p_request_id IS NULL OR p_use_indomitable IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_INPUT_INVALID');
  END IF;

  SELECT * INTO v_room FROM public.dnd_rooms
   WHERE room_code=upper(btrim(p_code)) AND invite_key=btrim(coalesce(p_invite,''))
   FOR SHARE;
  IF v_room.id IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_ROOM_INVALID');
  END IF;
  v_member:=gm_s02.member(v_room.id);
  IF v_member IS NULL OR gm_s02.uid() IS DISTINCT FROM auth.uid() THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_PLAYER_BINDING_INVALID');
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(
    'fighter-indomitable-concentration:'||v_room.id::text||':'||p_save_id::text,0));
  v_digest:='sha256:'||encode(sha256(convert_to(
    p_save_id::text||':'||p_use_indomitable::text||':fighter_indomitable_concentration_2014','UTF8')),'hex');
  -- The private decision ledger makes retries safe and permits only one decision
  -- for a failed concentration save, even when the client uses another request ID.
  IF EXISTS (
    SELECT 1 FROM gm_s02.fighter_indomitable_concentration_receipts_2014
     WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
  ) THEN
    SELECT result,request_digest INTO v_result,v_existing_digest
      FROM gm_s02.fighter_indomitable_concentration_receipts_2014
     WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id;
    IF v_existing_digest IS DISTINCT FROM v_digest THEN
      RETURN jsonb_build_object('status','conflict','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_result||jsonb_build_object('idempotent_replay',true);
  END IF;
  SELECT result INTO v_result
    FROM gm_s02.fighter_indomitable_concentration_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND save_id=p_save_id;
  IF FOUND THEN
    RETURN v_result||jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT encounter_id INTO v_encounter_id
    FROM gm_combat.pending_concentration_saves
   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member;
  IF v_encounter_id IS NULL THEN
    RETURN jsonb_build_object('status','not_found','error_code','S02_CONCENTRATION_SAVE_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id AND status='active'
     AND initiative_state->>'status'='active' FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','stale','error_code','S02_CONCENTRATION_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_pending FROM gm_combat.pending_concentration_saves
   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_pending.status<>'reroll_available'
     OR v_pending.result->>'status'<>'reroll_available'
     OR v_pending.result->>'success'<>'false'
     OR v_pending.result->>'fighter_indomitable_reroll_available' IS DISTINCT FROM 'true'
     OR v_pending.receipt_id IS NULL THEN
    RETURN jsonb_build_object('status','stale','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_DECISION_NOT_PENDING');
  END IF;

  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF NOT FOUND OR coalesce(v_player.character->'spellcasting'->>'concentration','')
       IS DISTINCT FROM v_pending.spell_id THEN
    UPDATE gm_combat.pending_concentration_saves
       SET status='superseded',resolved_at=clock_timestamp()
     WHERE save_id=p_save_id;
    RETURN jsonb_build_object('status','stale','error_code','S02_CONCENTRATION_CHANGED');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM auth.uid()
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR gm_s02.character_roll_signature(v_player.character)
          IS DISTINCT FROM gm_s02.character_roll_signature(v_binding.approved_sheet) THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_APPROVED_SHEET_STALE');
  END IF;
  IF coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_CHARACTER_LEVEL_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  v_fighter_level:=gm_s02.fighter_action_surge_level_2014(v_binding.approved_sheet);
  IF v_fighter_level NOT BETWEEN 9 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_LEVEL_REQUIRED');
  END IF;
  v_max_uses:=gm_s02.fighter_indomitable_uses_2014(v_fighter_level);
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_state.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','FIGHTER_INDOMITABLE_CONCENTRATION_COMBATANT_STALE');
  END IF;

  v_initial_result:=v_pending.result;
  v_success:=false;
  v_natural:=nullif(v_initial_result->>'natural','')::integer;
  v_total:=nullif(v_initial_result->>'total','')::integer;
  v_dice:=coalesce(v_initial_result->'dice','[]'::jsonb);
  v_mode:=CASE WHEN coalesce((v_initial_result->>'war_caster_advantage')::boolean,false)
    THEN 'advantage' ELSE coalesce(v_initial_result->>'mode','normal') END;
  v_new_uses:=NULL;

  IF p_use_indomitable THEN
    v_con:=nullif(v_binding.approved_sheet->'abilityScores'->>'con','')::integer;
    IF v_con IS NULL OR v_con NOT BETWEEN 3 AND 30 THEN
      RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_SAVE_SNAPSHOT_INVALID');
    END IF;
    v_modifier:=floor((v_con-10)::numeric/2)::integer;
    v_prof_bonus:=2+floor((v_level-1)::numeric/4)::integer;
    v_proficient:=gm_combat.has_constitution_save_proficiency_2014(v_binding.approved_sheet);
    v_save_bonus:=gm_combat.constitution_save_bonus_2014(v_binding.approved_sheet);
    SELECT * INTO v_resource FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable' FOR UPDATE;
    IF NOT FOUND THEN
      v_initial_uses:=coalesce(
        CASE WHEN coalesce(v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}','') ~ '^[0-9]{1,2}$'
          THEN (v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}')::integer END,
        v_max_uses
      );
      IF v_initial_uses NOT BETWEEN 0 AND v_max_uses THEN
        RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_RESOURCE_SNAPSHOT_INVALID');
      END IF;
      INSERT INTO gm_s02.class_feature_resources(room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision)
      VALUES(v_room.id,v_member,'fighter_indomitable',v_max_uses,v_initial_uses,'long_rest',v_binding.revision)
      ON CONFLICT(room_id,member_id,feature_key) DO NOTHING;
      SELECT * INTO v_resource FROM gm_s02.class_feature_resources
       WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable' FOR UPDATE;
    ELSE
      UPDATE gm_s02.class_feature_resources
         SET maximum_uses=v_max_uses,uses_remaining=least(uses_remaining,v_max_uses),
             reset_kind='long_rest',source_revision=v_binding.revision,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
      SELECT * INTO v_resource FROM gm_s02.class_feature_resources
       WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable' FOR UPDATE;
    END IF;
    IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
       OR v_resource.maximum_uses IS DISTINCT FROM v_max_uses
       OR v_resource.reset_kind IS DISTINCT FROM 'long_rest' OR v_resource.uses_remaining<1 THEN
      RETURN jsonb_build_object('status','rejected','error_code','FIGHTER_INDOMITABLE_NO_USES');
    END IF;

    v_natural:=1+floor(random()*20)::integer;
    IF v_mode IN ('advantage','disadvantage') THEN
      v_natural_b:=1+floor(random()*20)::integer;
      v_natural:=CASE WHEN v_mode='advantage' THEN greatest(v_natural,v_natural_b)
        ELSE least(v_natural,v_natural_b) END;
      v_dice:=jsonb_build_array(v_natural,v_natural_b);
    ELSE
      v_dice:=jsonb_build_array(v_natural);
    END IF;
    v_total:=v_natural+v_modifier+CASE WHEN v_proficient THEN v_prof_bonus ELSE 0 END+v_save_bonus;
    v_success:=v_total>=v_pending.save_dc;

    v_new_uses:=v_resource.uses_remaining-1;
    UPDATE gm_s02.class_feature_resources SET uses_remaining=v_new_uses,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
    v_character:=jsonb_set(v_player.character,'{classResources}',
      coalesce(v_player.character->'classResources','{}'::jsonb)||
        jsonb_build_object('fighter.indomitable',jsonb_build_object(
          'max',v_max_uses,'current',v_new_uses,'recharge','long_rest')),true);
    UPDATE public.dnd_players SET character=v_character
     WHERE id=v_member AND room_id=v_room.id;
    UPDATE gm_s02.bindings
       SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
         coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||
           jsonb_build_object('fighter.indomitable',jsonb_build_object(
             'max',v_max_uses,'current',v_new_uses,'recharge','long_rest')),true),
           approved_revision=revision
     WHERE room_id=v_room.id AND member_id=v_member
     RETURNING revision,approved_sheet INTO v_binding_revision,v_approved_sheet;
    IF v_approved_sheet IS NULL THEN
      RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_APPROVED_SHEET_SYNC_FAILED';
    END IF;
    UPDATE gm_s02.class_feature_resources SET source_revision=v_binding_revision
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable';
    UPDATE gm_combat.combatant_states SET
      sheet_snapshot=v_approved_sheet,source_revision=v_binding_revision,
      resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),'{fighter_indomitable}',
        jsonb_build_object('current',v_new_uses,'maximum',v_max_uses,
          'recharge','long_rest','last_spent_turn_id',NULL),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND encounter_id=v_encounter_id
       AND actor_id=v_member::text AND state_revision=v_state.state_revision;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_COMBATANT_SYNC_FAILED';
    END IF;
    v_indomitable_result:=jsonb_build_object(
      'feature_key','fighter_indomitable','ability','con',
      'original_total',v_initial_result->>'total','reroll_natural',v_natural,
      'reroll_dice',v_dice,'total',v_total,'save_dc',v_pending.save_dc,
      'success',v_success,'uses_spent',1,'uses_remaining',v_new_uses,
      'second_roll_is_final',true
    );
  ELSE
    SELECT uses_remaining INTO v_new_uses
      FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='fighter_indomitable'
     FOR UPDATE;
    IF NOT FOUND THEN
      v_new_uses:=coalesce(
        CASE WHEN coalesce(v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}','') ~ '^[0-9]{1,2}$'
          THEN (v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}')::integer END,
        v_max_uses
      );
    END IF;
    v_indomitable_result:=jsonb_build_object(
      'feature_key','fighter_indomitable','declined',true,
      'uses_spent',0,'uses_remaining',v_new_uses,'second_roll_is_final',false
    );
  END IF;

  v_result:=v_initial_result||jsonb_build_object(
    'status','resolved','natural',v_natural,'dice',v_dice,'total',v_total,
    'success',v_success,'concentration_now',CASE WHEN v_success THEN v_pending.spell_id ELSE '' END,
    'fighter_indomitable_reroll_available',false,
    'fighter_indomitable_decision',CASE WHEN p_use_indomitable THEN 'rerolled' ELSE 'accepted_failure' END,
    'fighter_indomitable',v_indomitable_result,
    'uses_spent',CASE WHEN p_use_indomitable THEN 1 ELSE 0 END,
    'uses_remaining',v_new_uses
  );
  IF NOT p_use_indomitable OR NOT v_success THEN
    PERFORM gm_combat.end_character_concentration_v1(
      v_room.id,v_encounter_id,v_member,v_pending.spell_id,'concentration_save_failed'
    );
  END IF;

  SELECT result INTO v_parent_result FROM gm_s02.receipts
   WHERE id=v_pending.receipt_id AND room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF v_parent_result IS NULL THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_PARENT_RECEIPT_MISSING';
  END IF;
  v_parent_result:=v_parent_result||jsonb_build_object(
    'status','resolved','natural',v_natural,'dice',v_dice,'total',v_total,
    'success',v_success,'concentration_now',CASE WHEN v_success THEN v_pending.spell_id ELSE '' END,
    'fighter_indomitable',v_indomitable_result,
    'fighter_indomitable_reroll_available',false
  );
  UPDATE gm_s02.receipts SET result=v_parent_result
   WHERE id=v_pending.receipt_id AND room_id=v_room.id AND member_id=v_member;

  UPDATE gm_combat.pending_concentration_saves
     SET status='resolved',result=v_result,resolved_at=clock_timestamp()
   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member;

  v_message:=format(
    'Yılmaz · Odaklanma Dayanıklılık kurtarışı · D20 [%s] · Toplam %s / ZN %s · %s · %s Yılmaz kullanımı harcandı',
    array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    v_total,v_pending.save_dc,
    CASE WHEN v_success THEN 'ODAKLANMA SÜRÜYOR' ELSE 'ODAKLANMA KIRILDI' END,
    CASE WHEN p_use_indomitable THEN '1' ELSE '0' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message,'party');

  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id
   RETURNING revision INTO v_encounter_revision;
  IF v_encounter_revision IS NULL THEN
    RAISE EXCEPTION 'FIGHTER_INDOMITABLE_CONCENTRATION_ENCOUNTER_UPDATE_FAILED';
  END IF;
  INSERT INTO gm_combat.domain_events(
    event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
    aggregate_revision,sequence_no,event_type,payload,visibility
  ) VALUES (
    v_event_id,v_operation_id,v_command_id,v_encounter_id,v_encounter.world_id,
    v_encounter.campaign_id,v_room.id,v_encounter_revision,1,
    'combat.spell.concentration_save_resolved',
    jsonb_build_object('save_id',p_save_id,'concentration_id',v_pending.concentration_id,
      'caster_member_id',v_member,'spell_id',v_pending.spell_id,
      'source_event_id',v_pending.source_event_id,'result',v_result),
    'room'
  );
  INSERT INTO gm_combat.transactional_outbox(
    event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
  ) VALUES (
    v_event_id,v_encounter_id,v_encounter.world_id,v_encounter.campaign_id,
    v_room.id,v_encounter_revision,'combat.spell.concentration_save_resolved',
    jsonb_build_object('event_id',v_event_id,'encounter_id',v_encounter_id,
      'event_type','combat.spell.concentration_save_resolved','result',v_result),
    'pending'
  );

  INSERT INTO gm_s02.fighter_indomitable_concentration_receipts_2014(
    room_id,member_id,save_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_save_id,p_request_id,v_digest,v_result);

  RETURN v_result;
END;
$function$;
ALTER FUNCTION public.s02_fighter_indomitable_concentration_decide_v1(text,text,uuid,uuid,boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_indomitable_concentration_decide_v1(text,text,uuid,uuid,boolean) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_fighter_indomitable_concentration_decide_v1(text,text,uuid,uuid,boolean) TO authenticated;


NOTIFY pgrst,'reload schema';
COMMIT;
