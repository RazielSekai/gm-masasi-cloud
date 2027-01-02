-- D&D 5e 2014 Monk: Diamond Soul (level 14).
-- All six saving throws are proficient; one failed saving throw per attempt may be rerolled for 1 Ki.
BEGIN;

ALTER TABLE gm_s02.permits
  ADD COLUMN IF NOT EXISTS is_saving_throw boolean NOT NULL DEFAULT false;

-- The isolated V4 + S-02 acceptance fixture installs the original Fighter
-- resource migration; extend its resource constraints for the Monk Ki pool.
ALTER TABLE gm_s02.class_feature_resources
  DROP CONSTRAINT IF EXISTS class_feature_resources_feature_key_check;
ALTER TABLE gm_s02.class_feature_resources
  ADD CONSTRAINT class_feature_resources_feature_key_check
  CHECK (feature_key IN ('second_wind','barbarian_rage','monk_ki'));
ALTER TABLE gm_s02.class_feature_resources
  DROP CONSTRAINT IF EXISTS class_feature_resources_maximum_uses_check;
ALTER TABLE gm_s02.class_feature_resources
  ADD CONSTRAINT class_feature_resources_maximum_uses_check
  CHECK (maximum_uses BETWEEN 0 AND 20);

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

-- Patch the common S-02 roll kernel so a GM-requested kurtarma uses saving-throw
-- proficiency (not skill proficiency). The original permission/receipt model stays intact.
DO $patch_roll_kernel$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(pg_get_functiondef('public.s02_roll_v2(text,uuid,text)'::regprocedure),E'\r\n',E'\n');
  v_old:='  c jsonb; score integer; lvl integer; rank integer:=0; ab integer; prof integer;'||E'\n'
    ||'  a integer; d integer; chosen integer; res jsonb; rid uuid;';
  v_new:='  c jsonb; score integer; lvl integer; rank integer:=0; ab integer; prof integer;'||E'\n'
    ||'  a integer; d integer; chosen integer; res jsonb; rid uuid;'||E'\n'
    ||'  v_save_proficient boolean:=false; v_save_bonus integer:=0;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_ROLL_KERNEL_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  if q.skill is not null then';
  v_new:='  if q.is_saving_throw then'||E'\n'
    ||'    v_save_proficient:=gm_combat.has_saving_throw_proficiency_2014(c,q.ability);'||E'\n'
    ||'    rank:=case when v_save_proficient then 1 else 0 end;'||E'\n'
    ||'  elsif q.skill is not null then';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_ROLL_KERNEL_SKILL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  ab:=floor((score-10)::numeric/2)::integer; prof:=2+floor((lvl-1)::numeric/4)::integer;'||E'\n'
    ||'  a:=1+floor(random()*20)::integer;';
  v_new:='  ab:=floor((score-10)::numeric/2)::integer; prof:=2+floor((lvl-1)::numeric/4)::integer;'||E'\n'
    ||'  if q.is_saving_throw then v_save_bonus:=gm_combat.saving_throw_bonus_2014(c,q.ability); end if;'||E'\n'
    ||'  a:=1+floor(random()*20)::integer;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_ROLL_KERNEL_MODIFIER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  res:=jsonb_build_object(''dice'',case when d is null then jsonb_build_array(a) else jsonb_build_array(a,d) end,'||E'\n'
    ||'    ''natural'',chosen,''natural_20'',chosen=20,''natural_1'',chosen=1,''ability'',q.ability,'||E'\n'
    ||'    ''skill'',q.skill,''ability_modifier'',ab,''proficiency_bonus'',prof,''rank'',rank,'||E'\n'
    ||'    ''modifier'',ab+prof*rank,''total'',chosen+ab+prof*rank,''mode'',q.mode);';
  v_new:='  res:=jsonb_build_object(''dice'',case when d is null then jsonb_build_array(a) else jsonb_build_array(a,d) end,'||E'\n'
    ||'    ''natural'',chosen,''natural_20'',chosen=20,''natural_1'',chosen=1,''ability'',q.ability,'||E'\n'
    ||'    ''skill'',q.skill,''ability_modifier'',ab,''proficiency_bonus'',prof,''rank'',rank,'||E'\n'
    ||'    ''saving_throw'',q.is_saving_throw,''proficient'',v_save_proficient,'||E'\n'
    ||'    ''saving_throw_bonus'',v_save_bonus,'||E'\n'
    ||'    ''modifier'',ab+prof*rank+v_save_bonus,''total'',chosen+ab+prof*rank+v_save_bonus,''mode'',q.mode);';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_ROLL_KERNEL_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_roll_kernel$;

-- Mark kurtarma permits, enrich their receipt with DC/outcome, and persist the
-- updated result for the story-feed renderer.
DO $patch_gm_roll_request$
DECLARE
  v_definition text;
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_roll_gm_request(text,text,text,text,integer)'::regprocedure
  ),E'\r\n',E'\n');

  v_definition:=replace(v_definition,'content_hash, sheet_revision',
    'content_hash, sheet_revision, is_saving_throw');
  v_definition:=regexp_replace(v_definition,
    'v_binding\.revision([[:space:]]*\);)',
    'v_binding.revision, v_kind=''kurtarma''\1');
  IF position('is_saving_throw' IN v_definition)=0
     OR position('v_kind=''kurtarma''' IN v_definition)=0 THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_GM_REQUEST_PERMIT_PATCH_FAILED';
  END IF;

  v_definition:=replace(v_definition,
    '''dc'',v_dc,''request_kind'',p_request_kind,''roll_message'',v_log_text',
    '''dc'',v_dc,''request_kind'',p_request_kind,''save_kind'',v_kind,''success'',case when v_kind=''kurtarma'' then (v_result->>''total'')::integer>=v_dc else null end,''roll_message'',v_log_text');
  IF position('save_kind' IN v_definition)=0 THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_GM_REQUEST_RESULT_PATCH_FAILED';
  END IF;

  v_definition:=replace(v_definition,'  v_output := v_roll || jsonb_build_object(',
    '  IF v_kind=''kurtarma'' THEN UPDATE gm_s02.receipts SET result=v_result WHERE id=(v_roll->>''receipt_id'')::uuid; END IF;'||E'\n'
    ||'  v_output := v_roll || jsonb_build_object(');
  IF position('UPDATE gm_s02.receipts SET result=v_result' IN v_definition)=0 THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_GM_REQUEST_RECEIPT_PATCH_FAILED';
  END IF;
  EXECUTE v_definition;
END;
$patch_gm_roll_request$;

-- Concentration saves use their own receipt pipeline; keep its save proficiency
-- in lockstep with the shared 2014 class/feat/Diamond Soul resolver.
DO $patch_concentration_save$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_roll_concentration_save_v1(text,text,uuid)'::regprocedure
  ),E'\r\n',E'\n');
  v_old:='  v_proficient:=CASE v_class'||E'\n'
    ||'    WHEN ''Barbarian'' THEN true'||E'\n'
    ||'    WHEN ''Fighter'' THEN true'||E'\n'
    ||'    WHEN ''Sorcerer'' THEN true'||E'\n'
    ||'    ELSE false END;';
  v_new:='  v_proficient:=gm_combat.has_saving_throw_proficiency_2014(v_sheet,''con'');';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_PROFICIENCY_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_concentration_save$;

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
REVOKE ALL ON TABLE gm_s02.monk_diamond_soul_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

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
  v_binding_revision bigint;
  v_approved_sheet jsonb;
  v_parent gm_s02.receipts%ROWTYPE;
  v_child gm_s02.spell_roll_receipts%ROWTYPE;
  v_permit gm_s02.permits%ROWTYPE;
  v_roll_request gm_s02.roll_requests%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_existing gm_s02.monk_diamond_soul_receipts_2014%ROWTYPE;
  v_encounter_id uuid;
  v_is_spell_save boolean:=false;
  v_level integer;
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
  v_new_ki integer;
  v_initial_ki integer;
  v_new_state_revision bigint;
  v_ki_state jsonb;
  v_character jsonb;
  v_digest text;
  v_result jsonb;
  v_parent_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'DIAMOND_SOUL_AUTHENTICATED_USER_REQUIRED'; END IF;
  IF p_s02_receipt_id IS NULL OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room FROM public.dnd_rooms
   WHERE room_code=upper(btrim(p_code))
     AND invite_key=btrim(coalesce(p_invite,'')) FOR SHARE;
  IF v_room.id IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_ROOM_INVALID');
  END IF;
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

  SELECT * INTO v_existing FROM gm_s02.monk_diamond_soul_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND parent_receipt_id=p_s02_receipt_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN v_existing.result||jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT * INTO v_parent FROM gm_s02.receipts
   WHERE id=p_s02_receipt_id AND room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_parent.consumed_at IS NULL OR v_parent.expires_at<=clock_timestamp() THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_FAILED_SAVE_RECEIPT_REQUIRED');
  END IF;
  -- Recheck after locking the parent receipt so concurrent request IDs cannot
  -- both spend Ki against the same failed saving throw.
  SELECT * INTO v_existing FROM gm_s02.monk_diamond_soul_receipts_2014
   WHERE room_id=v_room.id AND member_id=v_member AND parent_receipt_id=p_s02_receipt_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN v_existing.result||jsonb_build_object('idempotent_replay',true);
  END IF;
  v_parent_result:=v_parent.result;
  v_is_spell_save:=v_parent_result->>'roll_kind'='spell_saving_throw';

  IF v_is_spell_save THEN
    SELECT * INTO v_child FROM gm_s02.spell_roll_receipts
     WHERE parent_receipt_id=p_s02_receipt_id AND room_id=v_room.id
       AND member_id=v_member AND kind='saving_throw' FOR UPDATE;
    IF NOT FOUND OR v_child.success IS DISTINCT FROM false THEN
      RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_FAILED_SAVE_REQUIRED');
    END IF;
    v_encounter_id:=nullif(v_parent_result->>'encounter_id','')::uuid;
    SELECT * INTO v_encounter FROM gm_combat.encounters
     WHERE room_id=v_room.id AND encounter_id=v_encounter_id AND status='active'
       AND initiative_state->>'status'='active' FOR UPDATE;
    IF NOT FOUND THEN
      RETURN jsonb_build_object('status','conflict','error_code','DIAMOND_SOUL_ENCOUNTER_NOT_ACTIVE');
    END IF;
    SELECT * INTO v_state FROM gm_combat.combatant_states
     WHERE room_id=v_room.id AND encounter_id=v_encounter_id
       AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
    IF NOT FOUND OR v_state.state_revision IS DISTINCT FROM v_child.target_state_revision THEN
      RETURN jsonb_build_object('status','conflict','error_code','DIAMOND_SOUL_TARGET_STATE_CHANGED');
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
      RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_FAILED_SAVE_REQUIRED');
    END IF;
    v_ability:=gm_combat.normalize_ability_2014(v_parent_result->>'ability');
    v_dc:=nullif(v_roll_request.rpc_result #>> '{result,dc}','')::integer;
    v_mode:=coalesce(v_parent_result->>'mode','normal');
    v_auto_failure:=coalesce((v_parent_result->>'auto_failure')::boolean,false);
  END IF;

  IF v_ability IS NULL OR v_dc IS NULL OR v_dc NOT BETWEEN 1 AND 99 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_SAVE_SNAPSHOT_INVALID');
  END IF;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM gm_s02.uid() THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_PLAYER_BINDING_INVALID');
  END IF;
  IF v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_APPROVED_SHEET_STALE');
  END IF;
  IF regexp_replace(translate(lower(coalesce(
       v_binding.approved_sheet->>'class',v_binding.approved_sheet->>'className',''
     )),'çğıöşü','cgiosu'),'[^a-z0-9]','','g') NOT IN ('monk','kesis','kesish') THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_MONK_REQUIRED');
  END IF;
  IF coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}
  IF v_ability_score IS NULL OR v_ability_score NOT BETWEEN 3 AND 30 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_SAVE_SNAPSHOT_INVALID');
  END IF;
  v_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
  v_prof_bonus:=2+floor((v_level-1)::numeric/4)::integer;
  v_save_bonus:=gm_combat.saving_throw_bonus_2014(v_binding.approved_sheet,v_ability);

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki' FOR UPDATE;
  IF NOT FOUND THEN
    v_initial_ki:=coalesce(
      nullif(v_binding.approved_sheet #>> '{classResources,monk.ki,current}','')::integer,
      v_level
    );
    IF v_initial_ki NOT BETWEEN 0 AND v_level THEN
      RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_KI_SNAPSHOT_INVALID');
    END IF;
    INSERT INTO gm_s02.class_feature_resources(
      room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
    ) VALUES(v_room.id,v_member,'monk_ki',v_level,v_initial_ki,'short_or_long_rest',v_binding.revision)
    ON CONFLICT(room_id,member_id,feature_key) DO NOTHING;
    SELECT * INTO v_resource FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki' FOR UPDATE;
  ELSE
    UPDATE gm_s02.class_feature_resources
       SET maximum_uses=v_level,uses_remaining=least(uses_remaining,v_level),
           reset_kind='short_or_long_rest',source_revision=v_binding.revision,
           updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
    SELECT * INTO v_resource FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki' FOR UPDATE;
  END IF;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_NO_KI');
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
  v_total:=v_natural+v_modifier+v_prof_bonus+v_save_bonus;
  v_success:=NOT v_auto_failure AND v_total>=v_dc;

  v_new_ki:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources SET uses_remaining=v_new_ki,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';

  -- Character updates invalidate the previous approval and advance the binding
  -- revision. Re-approve the synchronized sheet before updating combat state.
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DIAMOND_SOUL_PLAYER_CHARACTER_MISSING'; END IF;
  v_ki_state:=jsonb_build_object('max',v_level,'current',v_new_ki,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_ki_state),true);
  UPDATE public.dnd_players SET character=v_character WHERE id=v_member AND room_id=v_room.id;
  UPDATE gm_s02.bindings
     SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
       coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_ki_state),true),
         approved_revision=revision
   WHERE room_id=v_room.id AND member_id=v_member
   RETURNING revision,approved_sheet INTO v_binding_revision,v_approved_sheet;
  IF v_binding_revision IS NULL OR v_approved_sheet IS NULL THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_APPROVED_SHEET_SYNC_FAILED';
  END IF;
  UPDATE gm_s02.class_feature_resources SET source_revision=v_binding_revision
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';

  -- Keep the active combatant's approved snapshot and Ki resource in step with
  -- the binding revision. Spell-save child receipts follow the new state revision.
  IF v_is_spell_save THEN
    v_new_state_revision:=v_state.state_revision+1;
    UPDATE gm_combat.combatant_states SET
      sheet_snapshot=v_approved_sheet,source_revision=v_binding_revision,
      resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
        jsonb_build_object('current',v_new_ki,'maximum',v_level,
          'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=v_new_state_revision,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND encounter_id=v_encounter_id
       AND actor_id=v_member::text AND state_revision=v_state.state_revision;
    IF NOT FOUND THEN RAISE EXCEPTION 'DIAMOND_SOUL_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;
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
          resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
            jsonb_build_object('current',v_new_ki,'maximum',v_level,
              'recharge','short_or_long_rest','last_spent_turn_id',null),true),
          state_revision=v_new_state_revision,updated_at=clock_timestamp()
         WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
           AND actor_id=v_member::text AND state_revision=v_state.state_revision;
        IF NOT FOUND THEN RAISE EXCEPTION 'DIAMOND_SOUL_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;
      END IF;
    END IF;
  END IF;

  v_result:=jsonb_build_object(
    'status','committed','feature_key','monk_diamond_soul',
    'parent_receipt_id',p_s02_receipt_id,'original_natural_roll',v_parent_result->>'natural',
    'reroll_natural',v_natural,'reroll_dice',v_dice,'mode',v_mode,
    'ability',v_ability,'ability_modifier',v_modifier,'proficiency_bonus',v_prof_bonus,
    'saving_throw_bonus',v_save_bonus,'total',v_total,'save_dc',v_dc,'success',v_success,
    'ki_spent',1,'ki_remaining',v_new_ki,'second_roll_is_final',true,
    'sheet_revision',v_binding_revision,'target_state_revision',v_new_state_revision
  );
  v_parent_result:=v_parent_result||jsonb_build_object(
    'natural',v_natural,'dice',v_dice,'total',v_total,'success',v_success,
    'modifier',v_modifier+v_prof_bonus+v_save_bonus,
    'sheet_revision',v_binding_revision,'diamond_soul',v_result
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
        'modifier',v_modifier+v_prof_bonus+v_save_bonus,
        'sheet_revision',v_binding_revision,'diamond_soul',v_result
      )
    ) WHERE permit_id=v_parent.permit_id AND room_id=v_room.id AND member_id=v_member;
  END IF;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',
    format('Elmas Ruh · %s kurtulma atışını yeniden attı · D20 [%s] · Toplam %s / DC %s · %s · 1 Ki harcandı',
      CASE v_ability WHEN 'str' THEN 'Güç' WHEN 'dex' THEN 'Çeviklik'
        WHEN 'con' THEN 'Dayanıklılık' WHEN 'int' THEN 'Zekâ'
        WHEN 'wis' THEN 'Bilgelik' ELSE 'Karizma' END,
      array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
      v_total,v_dc,CASE WHEN v_success THEN 'BAŞARILI' ELSE 'BAŞARISIZ' END),
    'party');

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
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_LEVEL_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 14 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_LEVEL_REQUIRED');
  END IF;
  v_ability_score:=nullif(v_binding.approved_sheet->'abilityScores'->>v_ability,'')::integer;
  IF v_ability_score IS NULL OR v_ability_score NOT BETWEEN 3 AND 30 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_SAVE_SNAPSHOT_INVALID');
  END IF;
  v_modifier:=floor((v_ability_score-10)::numeric/2)::integer;
  v_prof_bonus:=2+floor((v_level-1)::numeric/4)::integer;
  v_save_bonus:=gm_combat.saving_throw_bonus_2014(v_binding.approved_sheet,v_ability);

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki' FOR UPDATE;
  IF NOT FOUND THEN
    v_initial_ki:=coalesce(
      nullif(v_binding.approved_sheet #>> '{classResources,monk.ki,current}','')::integer,
      v_level
    );
    IF v_initial_ki NOT BETWEEN 0 AND v_level THEN
      RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_KI_SNAPSHOT_INVALID');
    END IF;
    INSERT INTO gm_s02.class_feature_resources(
      room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision
    ) VALUES(v_room.id,v_member,'monk_ki',v_level,v_initial_ki,'short_or_long_rest',v_binding.revision)
    ON CONFLICT(room_id,member_id,feature_key) DO NOTHING;
    SELECT * INTO v_resource FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki' FOR UPDATE;
  ELSE
    UPDATE gm_s02.class_feature_resources
       SET maximum_uses=v_level,uses_remaining=least(uses_remaining,v_level),
           reset_kind='short_or_long_rest',source_revision=v_binding.revision,
           updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
    SELECT * INTO v_resource FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki' FOR UPDATE;
  END IF;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_NO_KI');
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
  v_total:=v_natural+v_modifier+v_prof_bonus+v_save_bonus;
  v_success:=NOT v_auto_failure AND v_total>=v_dc;

  v_new_ki:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources SET uses_remaining=v_new_ki,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';

  -- Character updates invalidate the previous approval and advance the binding
  -- revision. Re-approve the synchronized sheet before updating combat state.
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DIAMOND_SOUL_PLAYER_CHARACTER_MISSING'; END IF;
  v_ki_state:=jsonb_build_object('max',v_level,'current',v_new_ki,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_ki_state),true);
  UPDATE public.dnd_players SET character=v_character WHERE id=v_member AND room_id=v_room.id;
  UPDATE gm_s02.bindings
     SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
       coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_ki_state),true),
         approved_revision=revision
   WHERE room_id=v_room.id AND member_id=v_member
   RETURNING revision,approved_sheet INTO v_binding_revision,v_approved_sheet;
  IF v_binding_revision IS NULL OR v_approved_sheet IS NULL THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_APPROVED_SHEET_SYNC_FAILED';
  END IF;
  UPDATE gm_s02.class_feature_resources SET source_revision=v_binding_revision
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';

  -- Keep the active combatant's approved snapshot and Ki resource in step with
  -- the binding revision. Spell-save child receipts follow the new state revision.
  IF v_is_spell_save THEN
    v_new_state_revision:=v_state.state_revision+1;
    UPDATE gm_combat.combatant_states SET
      sheet_snapshot=v_approved_sheet,source_revision=v_binding_revision,
      resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
        jsonb_build_object('current',v_new_ki,'maximum',v_level,
          'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=v_new_state_revision,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND encounter_id=v_encounter_id
       AND actor_id=v_member::text AND state_revision=v_state.state_revision;
    IF NOT FOUND THEN RAISE EXCEPTION 'DIAMOND_SOUL_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;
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
          resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
            jsonb_build_object('current',v_new_ki,'maximum',v_level,
              'recharge','short_or_long_rest','last_spent_turn_id',null),true),
          state_revision=v_new_state_revision,updated_at=clock_timestamp()
         WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
           AND actor_id=v_member::text AND state_revision=v_state.state_revision;
        IF NOT FOUND THEN RAISE EXCEPTION 'DIAMOND_SOUL_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;
      END IF;
    END IF;
  END IF;

  v_result:=jsonb_build_object(
    'status','committed','feature_key','monk_diamond_soul',
    'parent_receipt_id',p_s02_receipt_id,'original_natural_roll',v_parent_result->>'natural',
    'reroll_natural',v_natural,'reroll_dice',v_dice,'mode',v_mode,
    'ability',v_ability,'ability_modifier',v_modifier,'proficiency_bonus',v_prof_bonus,
    'saving_throw_bonus',v_save_bonus,'total',v_total,'save_dc',v_dc,'success',v_success,
    'ki_spent',1,'ki_remaining',v_new_ki,'second_roll_is_final',true,
    'sheet_revision',v_binding_revision,'target_state_revision',v_new_state_revision
  );
  v_parent_result:=v_parent_result||jsonb_build_object(
    'natural',v_natural,'dice',v_dice,'total',v_total,'success',v_success,
    'modifier',v_modifier+v_prof_bonus+v_save_bonus,
    'sheet_revision',v_binding_revision,'diamond_soul',v_result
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
        'modifier',v_modifier+v_prof_bonus+v_save_bonus,
        'sheet_revision',v_binding_revision,'diamond_soul',v_result
      )
    ) WHERE permit_id=v_parent.permit_id AND room_id=v_room.id AND member_id=v_member;
  END IF;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',
    format('Elmas Ruh · %s kurtulma atışını yeniden attı · D20 [%s] · Toplam %s / DC %s · %s · 1 Ki harcandı',
      CASE v_ability WHEN 'str' THEN 'Güç' WHEN 'dex' THEN 'Çeviklik'
        WHEN 'con' THEN 'Dayanıklılık' WHEN 'int' THEN 'Zekâ'
        WHEN 'wis' THEN 'Bilgelik' ELSE 'Karizma' END,
      array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
      v_total,v_dc,CASE WHEN v_success THEN 'BAŞARILI' ELSE 'BAŞARISIZ' END),
    'party');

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
