-- D&D 5e 2014 Monk Diamond Soul: allow the level-14 Ki reroll choice
-- before a failed concentration save ends the active concentration session.
BEGIN;

ALTER TABLE gm_combat.pending_concentration_saves
  DROP CONSTRAINT IF EXISTS pending_concentration_saves_status_check;
ALTER TABLE gm_combat.pending_concentration_saves
  ADD CONSTRAINT pending_concentration_saves_status_check
  CHECK (status = ANY (ARRAY['pending'::text,'reroll_available'::text,
    'resolved'::text,'superseded'::text,'cancelled'::text]));

CREATE TABLE gm_s02.monk_diamond_soul_concentration_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  save_id uuid NOT NULL REFERENCES gm_combat.pending_concentration_saves(save_id) ON DELETE RESTRICT,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id),
  UNIQUE(room_id,member_id,save_id)
);
ALTER TABLE gm_s02.monk_diamond_soul_concentration_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_s02.monk_diamond_soul_concentration_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.monk_diamond_soul_concentration_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_get_pending_concentration_saves_v1(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_pending jsonb;
BEGIN
  SELECT * INTO v_room FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite);
  IF v_room.id IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROOM_OR_INVITE_INVALID');
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'save_id',save_id,'spell_id',spell_id,'damage_amount',damage_amount,
    'save_dc',save_dc,'created_at',created_at,'status',status,
    'receipt_id',receipt_id,'result',result
  ) ORDER BY created_at),'[]'::jsonb)
    INTO v_pending
    FROM gm_combat.pending_concentration_saves
   WHERE room_id=v_room.id AND caster_member_id=v_member
     AND status IN ('pending','reroll_available');
  RETURN jsonb_build_object('status','ok','pending',v_pending);
END;
$fn$;
ALTER FUNCTION public.s02_get_pending_concentration_saves_v1(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_concentration_saves_v1(text,text)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_concentration_saves_v1(text,text)
  TO authenticated;

DO $patch_concentration_roll$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_count integer;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_roll_concentration_save_v1(text,text,uuid)'::regprocedure
  );

  v_old:=$old$
  v_war_caster boolean:=false;
  v_die_a integer;
$old$;
  v_new:=$new$
  v_war_caster boolean:=false;
  v_diamond_soul_reroll_available boolean:=false;
  v_ki_remaining integer;
  v_die_a integer;
$new$;
  IF position(v_old IN v_definition)=0
     OR position(v_old IN substring(v_definition FROM position(v_old IN v_definition)+length(v_old)))>0 THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_DECLARATION_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$
  IF v_pending.status='resolved' THEN
    RETURN coalesce(v_pending.result,jsonb_build_object('status','duplicate','save_id',p_save_id))
      || jsonb_build_object('status','duplicate','idempotent',true,'receipt_id',v_pending.receipt_id);
  END IF;
  IF v_pending.status<>'pending' THEN
$old$;
  v_new:=$new$
  IF v_pending.status='resolved' THEN
    RETURN coalesce(v_pending.result,jsonb_build_object('status','duplicate','save_id',p_save_id))
      || jsonb_build_object('status','duplicate','idempotent',true,'receipt_id',v_pending.receipt_id);
  END IF;
  IF v_pending.status='reroll_available' THEN
    RETURN coalesce(v_pending.result,jsonb_build_object('status','reroll_available','save_id',p_save_id))
      || jsonb_build_object('status','reroll_available','idempotent',true,'receipt_id',v_pending.receipt_id);
  END IF;
  IF v_pending.status<>'pending' THEN
$new$;
  v_count:=length(v_definition)-length(replace(v_definition,v_old,''));
  IF v_count<>length(v_old) THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_STATUS_ANCHOR_MISMATCH count=%',v_count/length(v_old);
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$
  IF NOT v_success THEN
    PERFORM gm_combat.end_character_concentration_v1(
      v_room.id,v_pending.encounter_id,v_member,v_pending.spell_id,'concentration_save_failed'
    );
  END IF;
$old$;
  v_new:=$new$
  IF NOT v_success
     AND translate(lower(btrim(coalesce(v_class,''))),'çğıöşü','cgiosu') IN ('monk','kesis','kesish')
     AND v_level>=14 THEN
    SELECT uses_remaining INTO v_ki_remaining
      FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
    IF NOT FOUND THEN
      v_ki_remaining:=CASE
        WHEN coalesce(v_player.character #>> '{classResources,monk.ki,current}','') ~ '^[0-9]{1,2}$'
          THEN (v_player.character #>> '{classResources,monk.ki,current}')::integer
        ELSE v_level
      END;
    END IF;
    v_diamond_soul_reroll_available:=coalesce(v_ki_remaining,0)>0;
  END IF;
  IF NOT v_success AND NOT v_diamond_soul_reroll_available THEN
    PERFORM gm_combat.end_character_concentration_v1(
      v_room.id,v_pending.encounter_id,v_member,v_pending.spell_id,'concentration_save_failed'
    );
  END IF;
$new$;
  IF length(v_definition)-length(replace(v_definition,v_old,''))<>length(v_old) THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_FAILURE_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$
    'status','resolved','save_id',p_save_id,'spell_id',v_pending.spell_id,
$old$;
  v_new:=$new$
    'status',CASE WHEN v_diamond_soul_reroll_available THEN 'reroll_available' ELSE 'resolved' END,
    'save_id',p_save_id,'spell_id',v_pending.spell_id,
$new$;
  IF length(v_definition)-length(replace(v_definition,v_old,''))<>length(v_old) THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_RESULT_STATUS_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$
    'roll_kind','concentration_save','ability','con','dice',
$old$;
  v_new:=$new$
    'roll_kind','concentration_save','ability','con','mode',v_mode,
    'saving_throw',true,'save_kind','kurtarma',
    'diamond_soul_reroll_available',v_diamond_soul_reroll_available,'dice',
$new$;
  IF length(v_definition)-length(replace(v_definition,v_old,''))<>length(v_old) THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_RESULT_KIND_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$
    'concentration_now',CASE WHEN v_success THEN v_pending.spell_id ELSE '' END,
$old$;
  v_new:=$new$
    'concentration_now',CASE WHEN v_success OR v_diamond_soul_reroll_available
      THEN v_pending.spell_id ELSE '' END,
$new$;
  IF length(v_definition)-length(replace(v_definition,v_old,''))<>length(v_old) THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_MARKER_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$
    v_total,CASE WHEN v_success THEN 'ODAKLANMA SÜRÜYOR' ELSE 'ODAKLANMA KIRILDI' END
$old$;
  v_new:=$new$
    v_total,CASE WHEN v_diamond_soul_reroll_available THEN 'ELMAS RUH SEÇİMİ BEKLENİYOR'
      WHEN v_success THEN 'ODAKLANMA SÜRÜYOR' ELSE 'ODAKLANMA KIRILDI' END
$new$;
  IF length(v_definition)-length(replace(v_definition,v_old,''))<>length(v_old) THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_MESSAGE_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$
    expires_at,content_hash,sheet_revision
$old$;
  v_new:=$new$
    expires_at,content_hash,sheet_revision,is_saving_throw
$new$;
  IF length(v_definition)-length(replace(v_definition,v_old,''))<>length(v_old) THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_PERMIT_COLUMN_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$
    coalesce(v_binding.revision,v_pending.source_revision)
$old$;
  v_new:=$new$
    coalesce(v_binding.revision,v_pending.source_revision),true
$new$;
  IF length(v_definition)-length(replace(v_definition,v_old,''))<>length(v_old) THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_PERMIT_VALUE_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$
  UPDATE gm_combat.pending_concentration_saves
     SET status='resolved',receipt_id=v_receipt_id,result=v_result,resolved_at=clock_timestamp()
   WHERE save_id=p_save_id;
$old$;
  v_new:=$new$
  UPDATE gm_combat.pending_concentration_saves
     SET status=CASE WHEN v_diamond_soul_reroll_available THEN 'reroll_available' ELSE 'resolved' END,
         receipt_id=v_receipt_id,result=v_result,
         resolved_at=CASE WHEN v_diamond_soul_reroll_available THEN NULL ELSE clock_timestamp() END
   WHERE save_id=p_save_id;
$new$;
  IF length(v_definition)-length(replace(v_definition,v_old,''))<>length(v_old) THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_PENDING_ANCHOR_MISMATCH';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old

CREATE OR REPLACE FUNCTION public.s02_monk_diamond_soul_concentration_decide_v1(
  p_code text,p_invite text,p_save_id uuid,p_request_id uuid,p_use_ki boolean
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
  v_diamond_result jsonb;
  v_character jsonb;
  v_approved_sheet jsonb;
  v_ki_state jsonb;
  v_digest text;
  v_existing_digest text;
  v_level integer;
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
  v_initial_ki integer;
  v_new_ki integer;
  v_new_state_revision bigint;
  v_encounter_revision bigint;
  v_message text;
  v_event_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_save_id IS NULL OR p_request_id IS NULL OR p_use_ki IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_CONCENTRATION_INPUT_INVALID');
  END IF;

  SELECT * INTO v_room FROM public.dnd_rooms
   WHERE room_code=upper(btrim(p_code)) AND invite_key=btrim(coalesce(p_invite,''))
   FOR SHARE;
  IF v_room.id IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_ROOM_INVALID');
  END IF;
  v_member:=gm_s02.member(v_room.id);
  IF v_member IS NULL OR gm_s02.uid() IS DISTINCT FROM auth.uid() THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_PLAYER_BINDING_INVALID');
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(
    'diamond-soul-concentration:'||v_room.id::text||':'||p_save_id::text,0));
  v_digest:='sha256:'||encode(sha256(convert_to(
    p_save_id::text||':'||p_use_ki::text||':diamond_soul_concentration_2014','UTF8')),'hex');
  -- The private decision ledger makes retries safe and permits only one decision
  -- for a failed concentration save, even when the client uses another request ID.
  IF EXISTS (
    SELECT 1 FROM gm_s02.monk_diamond_soul_concentration_receipts_2014
     WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
  ) THEN
    SELECT result,request_digest INTO v_result,v_existing_digest
      FROM gm_s02.monk_diamond_soul_concentration_receipts_2014
     WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id;
    IF v_existing_digest IS DISTINCT FROM v_digest THEN
      RETURN jsonb_build_object('status','conflict','error_code','DIAMOND_SOUL_CONCENTRATION_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_result||jsonb_build_object('idempotent_replay',true);
  END IF;
  SELECT result INTO v_result
    FROM gm_s02.monk_diamond_soul_concentration_receipts_2014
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
     OR v_pending.receipt_id IS NULL THEN
    RETURN jsonb_build_object('status','stale','error_code','DIAMOND_SOUL_CONCENTRATION_DECISION_NOT_PENDING');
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
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_CONCENTRATION_APPROVED_SHEET_STALE');
  END IF;
  IF translate(lower(btrim(coalesce(v_binding.approved_sheet->>'class',
       v_binding.approved_sheet->>'className',''))),'çğıöşü','cgiosu')
       NOT IN ('monk','kesis','kesish')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_MONK_REQUIRED');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 14 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_LEVEL_REQUIRED');
  END IF;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_state.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','DIAMOND_SOUL_CONCENTRATION_COMBATANT_STALE');
  END IF;

  v_initial_result:=v_pending.result;
  v_success:=false;
  v_natural:=nullif(v_initial_result->>'natural','')::integer;
  v_total:=nullif(v_initial_result->>'total','')::integer;
  v_dice:=coalesce(v_initial_result->'dice','[]'::jsonb);
  v_mode:=coalesce(v_initial_result->>'mode','normal');
  v_new_ki:=NULL;

  IF p_use_ki THEN
    v_con:=nullif(v_binding.approved_sheet->'abilityScores'->>'con','')::integer;
    IF v_con IS NULL OR v_con NOT BETWEEN 3 AND 30 THEN
      RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_SAVE_SNAPSHOT_INVALID');
    END IF;
    v_modifier:=floor((v_con-10)::numeric/2)::integer;
    v_prof_bonus:=2+floor((v_level-1)::numeric/4)::integer;
    v_proficient:=gm_combat.has_constitution_save_proficiency_2014(v_binding.approved_sheet);
    v_save_bonus:=gm_combat.constitution_save_bonus_2014(v_binding.approved_sheet);
    SELECT * INTO v_resource FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
     FOR UPDATE;

    IF NOT FOUND THEN
      v_initial_ki:=coalesce(
        CASE WHEN coalesce(v_binding.approved_sheet #>> '{classResources,monk.ki,current}','') ~ '^[0-9]{1,2}$'
          THEN (v_binding.approved_sheet #>> '{classResources,monk.ki,current}')::integer END,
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
    v_total:=v_natural+v_modifier+CASE WHEN v_proficient THEN v_prof_bonus ELSE 0 END+v_save_bonus;
    v_success:=v_total>=v_pending.save_dc;

    v_new_ki:=v_resource.uses_remaining-1;
    UPDATE gm_s02.class_feature_resources SET uses_remaining=v_new_ki,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
    v_character:=jsonb_set(v_player.character,'{classResources}',
      coalesce(v_player.character->'classResources','{}'::jsonb)||
        jsonb_build_object('monk.ki',jsonb_build_object(
          'max',v_level,'current',v_new_ki,'recharge','short_or_long_rest')),true);
    UPDATE public.dnd_players SET character=v_character
     WHERE id=v_member AND room_id=v_room.id;
    UPDATE gm_s02.bindings
       SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
         coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||
           jsonb_build_object('monk.ki',jsonb_build_object(
             'max',v_level,'current',v_new_ki,'recharge','short_or_long_rest')),true),
           approved_revision=revision
     WHERE room_id=v_room.id AND member_id=v_member
     RETURNING revision,approved_sheet INTO v_binding_revision,v_approved_sheet;
    IF v_approved_sheet IS NULL THEN
      RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_APPROVED_SHEET_SYNC_FAILED';
    END IF;
    UPDATE gm_s02.class_feature_resources SET source_revision=v_binding_revision
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
    UPDATE gm_combat.combatant_states SET
      sheet_snapshot=v_approved_sheet,source_revision=v_binding_revision,
      resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
        jsonb_build_object('current',v_new_ki,'maximum',v_level,
          'recharge','short_or_long_rest','last_spent_turn_id',NULL),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND encounter_id=v_encounter_id
       AND actor_id=v_member::text AND state_revision=v_state.state_revision;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_COMBATANT_SYNC_FAILED';
    END IF;
    v_diamond_result:=jsonb_build_object(
      'feature_key','monk_diamond_soul','ability','con',
      'original_total',v_initial_result->>'total','reroll_natural',v_natural,
      'reroll_dice',v_dice,'total',v_total,'save_dc',v_pending.save_dc,
      'success',v_success,'ki_spent',1,'ki_remaining',v_new_ki,
      'second_roll_is_final',true
    );
  ELSE
    v_diamond_result:=jsonb_build_object(
      'feature_key','monk_diamond_soul','declined',true,
      'ki_spent',0,'second_roll_is_final',false
    );
  END IF;

  v_result:=v_initial_result||jsonb_build_object(
    'status','resolved','natural',v_natural,'dice',v_dice,'total',v_total,
    'success',v_success,'concentration_now',CASE WHEN v_success THEN v_pending.spell_id ELSE '' END,
    'diamond_soul_reroll_available',false,
    'diamond_soul_decision',CASE WHEN p_use_ki THEN 'rerolled' ELSE 'accepted_failure' END,
    'diamond_soul',v_diamond_result,
    'ki_spent',CASE WHEN p_use_ki THEN 1 ELSE 0 END,
    'ki_remaining',v_new_ki
  );
  IF NOT p_use_ki OR NOT v_success THEN
    PERFORM gm_combat.end_character_concentration_v1(
      v_room.id,v_encounter_id,v_member,v_pending.spell_id,'concentration_save_failed'
    );
  END IF;

  SELECT result INTO v_parent_result FROM gm_s02.receipts
   WHERE id=v_pending.receipt_id AND room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF v_parent_result IS NULL THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_PARENT_RECEIPT_MISSING';
  END IF;
  v_parent_result:=v_parent_result||jsonb_build_object(
    'status','resolved','natural',v_natural,'dice',v_dice,'total',v_total,
    'success',v_success,'concentration_now',CASE WHEN v_success THEN v_pending.spell_id ELSE '' END,
    'diamond_soul',v_diamond_result,
    'diamond_soul_reroll_available',false
  );
  UPDATE gm_s02.receipts SET result=v_parent_result
   WHERE id=v_pending.receipt_id AND room_id=v_room.id AND member_id=v_member;

  UPDATE gm_combat.pending_concentration_saves
     SET status='resolved',result=v_result,resolved_at=clock_timestamp()
   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member;

  v_message:=format(
    'Elmas Ruh · Odaklanma Dayanıklılık kurtarışı · D20 [%s] · Toplam %s / ZN %s · %s · %s Ki harcandı',
    array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    v_total,v_pending.save_dc,
    CASE WHEN v_success THEN 'ODAKLANMA SÜRÜYOR' ELSE 'ODAKLANMA KIRILDI' END,
    CASE WHEN p_use_ki THEN '1' ELSE '0' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message,'party');

  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id
   RETURNING revision INTO v_encounter_revision;
  IF v_encounter_revision IS NULL THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_ENCOUNTER_UPDATE_FAILED';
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

  INSERT INTO gm_s02.monk_diamond_soul_concentration_receipts_2014(
    room_id,member_id,save_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_save_id,p_request_id,v_digest,v_result);

  RETURN v_result;
END;
$function$;
ALTER FUNCTION public.s02_monk_diamond_soul_concentration_decide_v1(text,text,uuid,uuid,boolean)
  OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_monk_diamond_soul_concentration_decide_v1(text,text,uuid,uuid,boolean)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.s02_monk_diamond_soul_concentration_decide_v1(text,text,uuid,uuid,boolean)
  TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
combat.spell.concentration_save_resolved'$old$;
  v_new:=$new$CASE WHEN v_diamond_soul_reroll_available
    THEN 'combat.spell.concentration_save_reroll_pending'
    ELSE 'combat.spell.concentration_save_resolved' END$new$;
  v_count:=length(v_definition)-length(replace(v_definition,v_old,''));
  IF v_count<>3*length(v_old) THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_EVENT_ANCHOR_MISMATCH count=%',
      v_count/length(v_old);
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_concentration_roll$;

CREATE OR REPLACE FUNCTION public.s02_monk_diamond_soul_concentration_decide_v1(
  p_code text,p_invite text,p_save_id uuid,p_request_id uuid,p_use_ki boolean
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
  v_diamond_result jsonb;
  v_character jsonb;
  v_approved_sheet jsonb;
  v_ki_state jsonb;
  v_digest text;
  v_existing_digest text;
  v_level integer;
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
  v_initial_ki integer;
  v_new_ki integer;
  v_new_state_revision bigint;
  v_encounter_revision bigint;
  v_message text;
  v_event_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_save_id IS NULL OR p_request_id IS NULL OR p_use_ki IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_CONCENTRATION_INPUT_INVALID');
  END IF;

  SELECT * INTO v_room FROM public.dnd_rooms
   WHERE room_code=upper(btrim(p_code)) AND invite_key=btrim(coalesce(p_invite,''))
   FOR SHARE;
  IF v_room.id IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_ROOM_INVALID');
  END IF;
  v_member:=gm_s02.member(v_room.id);
  IF v_member IS NULL OR gm_s02.uid() IS DISTINCT FROM auth.uid() THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_PLAYER_BINDING_INVALID');
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(
    'diamond-soul-concentration:'||v_room.id::text||':'||p_save_id::text,0));
  v_digest:='sha256:'||encode(sha256(convert_to(
    p_save_id::text||':'||p_use_ki::text||':diamond_soul_concentration_2014','UTF8')),'hex');
  -- The private decision ledger makes retries safe and permits only one decision
  -- for a failed concentration save, even when the client uses another request ID.
  IF EXISTS (
    SELECT 1 FROM gm_s02.monk_diamond_soul_concentration_receipts_2014
     WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id
  ) THEN
    SELECT result,request_digest INTO v_result,v_existing_digest
      FROM gm_s02.monk_diamond_soul_concentration_receipts_2014
     WHERE room_id=v_room.id AND member_id=v_member AND request_id=p_request_id;
    IF v_existing_digest IS DISTINCT FROM v_digest THEN
      RETURN jsonb_build_object('status','conflict','error_code','DIAMOND_SOUL_CONCENTRATION_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_result||jsonb_build_object('idempotent_replay',true);
  END IF;
  SELECT result INTO v_result
    FROM gm_s02.monk_diamond_soul_concentration_receipts_2014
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
     OR v_pending.receipt_id IS NULL THEN
    RETURN jsonb_build_object('status','stale','error_code','DIAMOND_SOUL_CONCENTRATION_DECISION_NOT_PENDING');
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
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_CONCENTRATION_APPROVED_SHEET_STALE');
  END IF;
  IF translate(lower(btrim(coalesce(v_binding.approved_sheet->>'class',
       v_binding.approved_sheet->>'className',''))),'çğıöşü','cgiosu')
       NOT IN ('monk','kesis','kesish')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_MONK_REQUIRED');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 14 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_LEVEL_REQUIRED');
  END IF;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_state.source_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','DIAMOND_SOUL_CONCENTRATION_COMBATANT_STALE');
  END IF;

  v_initial_result:=v_pending.result;
  v_success:=false;
  v_natural:=nullif(v_initial_result->>'natural','')::integer;
  v_total:=nullif(v_initial_result->>'total','')::integer;
  v_dice:=coalesce(v_initial_result->'dice','[]'::jsonb);
  v_mode:=coalesce(v_initial_result->>'mode','normal');
  v_new_ki:=NULL;

  IF p_use_ki THEN
    v_con:=nullif(v_binding.approved_sheet->'abilityScores'->>'con','')::integer;
    IF v_con IS NULL OR v_con NOT BETWEEN 3 AND 30 THEN
      RETURN jsonb_build_object('status','rejected','error_code','DIAMOND_SOUL_SAVE_SNAPSHOT_INVALID');
    END IF;
    v_modifier:=floor((v_con-10)::numeric/2)::integer;
    v_prof_bonus:=2+floor((v_level-1)::numeric/4)::integer;
    v_proficient:=gm_combat.has_constitution_save_proficiency_2014(v_binding.approved_sheet);
    v_save_bonus:=gm_combat.constitution_save_bonus_2014(v_binding.approved_sheet);
    SELECT * INTO v_resource FROM gm_s02.class_feature_resources
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
     FOR UPDATE;

    IF NOT FOUND THEN
      v_initial_ki:=coalesce(
        CASE WHEN coalesce(v_binding.approved_sheet #>> '{classResources,monk.ki,current}','') ~ '^[0-9]{1,2}$'
          THEN (v_binding.approved_sheet #>> '{classResources,monk.ki,current}')::integer END,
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
    v_total:=v_natural+v_modifier+CASE WHEN v_proficient THEN v_prof_bonus ELSE 0 END+v_save_bonus;
    v_success:=v_total>=v_pending.save_dc;

    v_new_ki:=v_resource.uses_remaining-1;
    UPDATE gm_s02.class_feature_resources SET uses_remaining=v_new_ki,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
    v_character:=jsonb_set(v_player.character,'{classResources}',
      coalesce(v_player.character->'classResources','{}'::jsonb)||
        jsonb_build_object('monk.ki',jsonb_build_object(
          'max',v_level,'current',v_new_ki,'recharge','short_or_long_rest')),true);
    UPDATE public.dnd_players SET character=v_character
     WHERE id=v_member AND room_id=v_room.id;
    UPDATE gm_s02.bindings
       SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
         coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||
           jsonb_build_object('monk.ki',jsonb_build_object(
             'max',v_level,'current',v_new_ki,'recharge','short_or_long_rest')),true),
           approved_revision=revision
     WHERE room_id=v_room.id AND member_id=v_member
     RETURNING revision,approved_sheet INTO v_binding_revision,v_approved_sheet;
    IF v_approved_sheet IS NULL THEN
      RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_APPROVED_SHEET_SYNC_FAILED';
    END IF;
    UPDATE gm_s02.class_feature_resources SET source_revision=v_binding_revision
     WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
    UPDATE gm_combat.combatant_states SET
      sheet_snapshot=v_approved_sheet,source_revision=v_binding_revision,
      resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
        jsonb_build_object('current',v_new_ki,'maximum',v_level,
          'recharge','short_or_long_rest','last_spent_turn_id',NULL),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND encounter_id=v_encounter_id
       AND actor_id=v_member::text AND state_revision=v_state.state_revision;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_COMBATANT_SYNC_FAILED';
    END IF;
    v_diamond_result:=jsonb_build_object(
      'feature_key','monk_diamond_soul','ability','con',
      'original_total',v_initial_result->>'total','reroll_natural',v_natural,
      'reroll_dice',v_dice,'total',v_total,'save_dc',v_pending.save_dc,
      'success',v_success,'ki_spent',1,'ki_remaining',v_new_ki,
      'second_roll_is_final',true
    );
  ELSE
    v_diamond_result:=jsonb_build_object(
      'feature_key','monk_diamond_soul','declined',true,
      'ki_spent',0,'second_roll_is_final',false
    );
  END IF;

  v_result:=v_initial_result||jsonb_build_object(
    'status','resolved','natural',v_natural,'dice',v_dice,'total',v_total,
    'success',v_success,'concentration_now',CASE WHEN v_success THEN v_pending.spell_id ELSE '' END,
    'diamond_soul_reroll_available',false,
    'diamond_soul_decision',CASE WHEN p_use_ki THEN 'rerolled' ELSE 'accepted_failure' END,
    'diamond_soul',v_diamond_result,
    'ki_spent',CASE WHEN p_use_ki THEN 1 ELSE 0 END,
    'ki_remaining',v_new_ki
  );
  IF NOT p_use_ki OR NOT v_success THEN
    PERFORM gm_combat.end_character_concentration_v1(
      v_room.id,v_encounter_id,v_member,v_pending.spell_id,'concentration_save_failed'
    );
  END IF;

  SELECT result INTO v_parent_result FROM gm_s02.receipts
   WHERE id=v_pending.receipt_id AND room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF v_parent_result IS NULL THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_PARENT_RECEIPT_MISSING';
  END IF;
  v_parent_result:=v_parent_result||jsonb_build_object(
    'status','resolved','natural',v_natural,'dice',v_dice,'total',v_total,
    'success',v_success,'concentration_now',CASE WHEN v_success THEN v_pending.spell_id ELSE '' END,
    'diamond_soul',v_diamond_result,
    'diamond_soul_reroll_available',false
  );
  UPDATE gm_s02.receipts SET result=v_parent_result
   WHERE id=v_pending.receipt_id AND room_id=v_room.id AND member_id=v_member;

  UPDATE gm_combat.pending_concentration_saves
     SET status='resolved',result=v_result,resolved_at=clock_timestamp()
   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member;

  v_message:=format(
    'Elmas Ruh · Odaklanma Dayanıklılık kurtarışı · D20 [%s] · Toplam %s / ZN %s · %s · %s Ki harcandı',
    array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    v_total,v_pending.save_dc,
    CASE WHEN v_success THEN 'ODAKLANMA SÜRÜYOR' ELSE 'ODAKLANMA KIRILDI' END,
    CASE WHEN p_use_ki THEN '1' ELSE '0' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message,'party');

  UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter_id
   RETURNING revision INTO v_encounter_revision;
  IF v_encounter_revision IS NULL THEN
    RAISE EXCEPTION 'DIAMOND_SOUL_CONCENTRATION_ENCOUNTER_UPDATE_FAILED';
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

  INSERT INTO gm_s02.monk_diamond_soul_concentration_receipts_2014(
    room_id,member_id,save_id,request_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_save_id,p_request_id,v_digest,v_result);

  RETURN v_result;
END;
$function$;
ALTER FUNCTION public.s02_monk_diamond_soul_concentration_decide_v1(text,text,uuid,uuid,boolean)
  OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_monk_diamond_soul_concentration_decide_v1(text,text,uuid,uuid,boolean)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.s02_monk_diamond_soul_concentration_decide_v1(text,text,uuid,uuid,boolean)
  TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
