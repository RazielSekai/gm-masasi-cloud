-- D&D 5e 2014 Bard: Countercharm (Karşıezgi), level 6.
-- A performance grants advantage only on marked saves against charmed/frightened,
-- to allies who can hear the Bard and are within 30 feet at the time of the save.
BEGIN;

CREATE TABLE gm_s02.bard_countercharm_effects_2014 (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  bard_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  turn_id uuid NOT NULL,
  started_round_no integer NOT NULL CHECK (started_round_no>=1),
  started_turn_index integer NOT NULL CHECK (started_turn_index>=0),
  expires_round_no integer NOT NULL CHECK (expires_round_no>=1),
  expires_turn_index integer NOT NULL CHECK (expires_turn_index>=0),
  status text NOT NULL DEFAULT 'active'
    CHECK (status IN ('active','expired','interrupted')),
  activated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  ended_at timestamptz,
  result jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(result)='object'),
  UNIQUE (room_id,bard_member_id,request_id)
);
ALTER TABLE gm_s02.bard_countercharm_effects_2014 OWNER TO postgres;
ALTER TABLE gm_s02.bard_countercharm_effects_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.bard_countercharm_effects_2014
  FROM PUBLIC,anon,authenticated,service_role;
CREATE UNIQUE INDEX bard_countercharm_one_active_per_bard_2014
  ON gm_s02.bard_countercharm_effects_2014(room_id,encounter_id,bard_member_id)
  WHERE status='active';
CREATE INDEX bard_countercharm_active_lookup_2014
  ON gm_s02.bard_countercharm_effects_2014(room_id,encounter_id,status,expires_round_no,expires_turn_index);

CREATE OR REPLACE FUNCTION gm_s02.interrupt_bard_countercharm_on_incapacitation_2014()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,gm_s02
AS $fn$
BEGIN
  IF NEW.conditions IS DISTINCT FROM OLD.conditions
     AND EXISTS (
       SELECT 1
         FROM jsonb_array_elements(
           CASE WHEN jsonb_typeof(NEW.conditions)='array'
             THEN NEW.conditions ELSE '[]'::jsonb END
         ) c(value)
        WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
          c.value->>'displayName',c.value #>> '{}')) IN
          ('incapacitated','paralyzed','stunned','unconscious','petrified','silenced',
           'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','susturulmuş')
     ) THEN
    UPDATE gm_s02.bard_countercharm_effects_2014
       SET status='interrupted',ended_at=clock_timestamp()
     WHERE room_id=NEW.room_id AND encounter_id=NEW.encounter_id
       AND bard_member_id=CASE WHEN NEW.actor_type='player' THEN NEW.actor_id::uuid ELSE NULL END
       AND status='active';
  END IF;
  RETURN NEW;
END;
$fn$;
ALTER FUNCTION gm_s02.interrupt_bard_countercharm_on_incapacitation_2014() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.interrupt_bard_countercharm_on_incapacitation_2014()
  FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS gm_combat_bard_countercharm_interruption_2014
  ON gm_combat.combatant_states;
CREATE TRIGGER gm_combat_bard_countercharm_interruption_2014
AFTER UPDATE OF conditions ON gm_combat.combatant_states
FOR EACH ROW EXECUTE FUNCTION gm_s02.interrupt_bard_countercharm_on_incapacitation_2014();

CREATE OR REPLACE FUNCTION public.s02_bard_countercharm_v1(
  p_code text,
  p_invite text,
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
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_existing gm_s02.bard_countercharm_effects_2014%ROWTYPE;
  v_level integer;
  v_effect_id uuid;
  v_result jsonb;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_AUTH_OR_INPUT_INVALID';
  END IF;
  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_existing
    FROM gm_s02.bard_countercharm_effects_2014
   WHERE room_id=v_room.id AND bard_member_id=v_member AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN jsonb_build_object('status','duplicate','receipt_id',v_existing.id,
      'result',v_existing.result,'idempotent_replay',true);
  END IF;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_APPROVED_SHEET_REQUIRED';
  END IF;
  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('bard','ozan','buyucu ozan')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_BARD_REQUIRED';
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level<6 OR v_level>20 THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_LEVEL_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
     AND initiative_state->>'current_actor_id'=v_member::text
   ORDER BY updated_at DESC,created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_NOT_OWN_TURN'; END IF;
  SELECT * INTO v_turn
    FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   FOR UPDATE;
  IF NOT FOUND OR v_turn.actor_id IS DISTINCT FROM v_member::text
     OR v_turn.round_no IS DISTINCT FROM coalesce((v_encounter.initiative_state->>'round')::integer,1)
     OR v_turn.turn_index IS DISTINCT FROM coalesce((v_encounter.initiative_state->>'turn_index')::integer,0) THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_TURN_STATE_INVALID';
  END IF;
  IF v_turn.action_used THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_ACTION_ALREADY_USED';
  END IF;

  SELECT * INTO v_state
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR EXISTS (
    SELECT 1 FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(v_state.conditions)='array'
        THEN v_state.conditions ELSE '[]'::jsonb END
    ) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',
      c.value->>'displayName',c.value #>> '{}')) IN
      ('incapacitated','paralyzed','stunned','unconscious','petrified','silenced',
       'etkisizleştirilmiş','felçli','sersemlemiş','bilinçsiz','taşlaşmış','susturulmuş')
  ) THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_SOURCE_CANNOT_PERFORM';
  END IF;

  UPDATE gm_s02.bard_countercharm_effects_2014
     SET status='expired',ended_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND bard_member_id=v_member AND status='active'
     AND (expires_round_no<v_turn.round_no OR
       (expires_round_no=v_turn.round_no AND expires_turn_index<v_turn.turn_index));
  -- The Bard may use a later turn's action to continue/restart the performance.
  UPDATE gm_s02.bard_countercharm_effects_2014
     SET status='expired',ended_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND bard_member_id=v_member AND status='active';

  UPDATE gm_combat.turn_economy
     SET action_used=true,revision=revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text AND turn_id=v_turn.turn_id AND action_used=false;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_ACTION_RACE'; END IF;

  v_result:=jsonb_build_object(
    'feature_key','bard_countercharm','feature_name','Karşıezgi',
    'bard_level',v_level,'started_round_no',v_turn.round_no,
    'started_turn_index',v_turn.turn_index,
    'expires_round_no',v_turn.round_no+1,
    'expires_turn_index',v_turn.turn_index,
    'range_feet',30,'conditions',jsonb_build_array('charmed','frightened'),
    'uses_action',true
  );
  INSERT INTO gm_s02.bard_countercharm_effects_2014(
    room_id,encounter_id,bard_member_id,request_id,turn_id,
    started_round_no,started_turn_index,expires_round_no,expires_turn_index,result
  ) VALUES (
    v_room.id,v_encounter.encounter_id,v_member,p_request_id,v_turn.turn_id,
    v_turn.round_no,v_turn.turn_index,v_turn.round_no+1,v_turn.turn_index,v_result
  ) RETURNING id INTO v_effect_id;

  UPDATE gm_combat.combatant_states
     SET resource_snapshot=jsonb_set(
       coalesce(resource_snapshot,'{}'::jsonb),'{bard_countercharm}',
       jsonb_build_object('status','active','effect_id',v_effect_id,
         'expires_round_no',v_turn.round_no+1,'expires_turn_index',v_turn.turn_index),true
     ),
     state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',
    'Karşıezgi · Ozan müzik veya sözlerle koruyucu bir performans başlatıyor. 30 fit içinde onu duyabilen müttefikler, Korkmuş veya Cezbedilmiş olmaya karşı kurtarma atışlarında avantaj kazanır.',
    'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_effect_id,'result',v_result);
END;
$fn$;
ALTER FUNCTION public.s02_bard_countercharm_v1(text,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_countercharm_v1(text,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_countercharm_v1(text,text,uuid) TO authenticated;

DO $patch_bard_countercharm_rolls$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_position integer;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_request(text,text,text,text,integer)'::regprocedure),
    E'\r',''
  );

  v_old:='  v_skill text;';
  v_new:='  v_skill text;'
    || E'\n  v_condition text;'
    || E'\n  v_mode text:=''normal'';'
    || E'\n  v_countercharm_cancelled boolean:=false;'
    || E'\n  v_turn_snapshot gm_combat.turn_economy%ROWTYPE;'
    || E'\n  v_countercharm gm_s02.bard_countercharm_effects_2014%ROWTYPE;'
    || E'\n  v_countercharm_bard gm_combat.combatant_states%ROWTYPE;'
    || E'\n  v_countercharm_target gm_combat.combatant_states%ROWTYPE;'
    || E'\n  v_countercharm_distance jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_ROLL_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='|stealth|survival))?';
  v_new:='|stealth|survival|charmed|frightened))?';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_ROLL_MARKER_PATTERN_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='v_skill := nullif(lower(v_match[7]), '''');';
  v_new:=v_old||E'\n       v_condition:=NULL;'
    || E'\n       IF v_skill IN (''charmed'',''frightened'') THEN'
    || E'\n         v_condition:=v_skill; v_skill:=NULL;'
    || E'\n       END IF;'
    || E'\n       IF v_condition IS NOT NULL AND v_kind<>''kurtarma'' THEN'
    || E'\n         CONTINUE;'
    || E'\n       END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_CONDITION_PARSE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='format(''ZAR_ISTEGI|%s|%s|%s|%s|%s'', coalesce(v_target::text,''single-player''), v_ability, v_dc, v_kind, coalesce(v_skill,''''));';
  v_new:='format(''ZAR_ISTEGI|%s|%s|%s|%s|%s|%s'', coalesce(v_target::text,''single-player''), v_ability, v_dc, v_kind, coalesce(v_skill,''''), coalesce(v_condition,''''));';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_MARKER_CONTENT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Insert immediately before the first missing-check-marker guard, after
  -- candidate parsing. Position-based insertion avoids brittle indentation.
  v_position:=position('if v_marker_index < 0 then' IN v_definition);
  IF v_position=0 THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_ADVANTAGE_INSERT_ANCHOR_MISSING';
  END IF;
  v_new:=E'
    IF v_condition IN (''charmed'',''frightened'') THEN
      SELECT * INTO v_turn_snapshot FROM gm_combat.turn_economy
       WHERE room_id=v_room.id
         AND encounter_id=(SELECT encounter_id FROM gm_combat.encounters
           WHERE room_id=v_room.id AND status=''active''
           ORDER BY updated_at DESC,created_at DESC LIMIT 1);
      IF FOUND THEN
        FOR v_countercharm IN
          SELECT * FROM gm_s02.bard_countercharm_effects_2014
           WHERE room_id=v_room.id AND encounter_id=v_turn_snapshot.encounter_id
             AND status=''active''
             AND (v_turn_snapshot.round_no<expires_round_no OR
               (v_turn_snapshot.round_no=expires_round_no AND
                v_turn_snapshot.turn_index<=expires_turn_index))
           ORDER BY activated_at DESC
        LOOP
          SELECT * INTO v_countercharm_bard FROM gm_combat.combatant_states
           WHERE room_id=v_room.id AND encounter_id=v_turn_snapshot.encounter_id
             AND actor_id=v_countercharm.bard_member_id::text;
          IF v_countercharm_bard.actor_id IS NULL THEN CONTINUE; END IF;
          SELECT * INTO v_countercharm_target FROM gm_combat.combatant_states
           WHERE room_id=v_room.id AND encounter_id=v_turn_snapshot.encounter_id
             AND actor_id=v_member::text;
          IF NOT FOUND THEN CONTINUE; END IF;
          IF EXISTS (
            SELECT 1 FROM jsonb_array_elements(coalesce(v_countercharm_bard.conditions,''[]''::jsonb)) c(value)
             WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',
               c.value->>''displayName'',c.value #>> ''{}'')) IN
               (''incapacitated'',''paralyzed'',''stunned'',''unconscious'',''petrified'',''silenced'',
                ''etkisizleştirilmiş'',''felçli'',''sersemlemiş'',''bilinçsiz'',''taşlaşmış'',''susturulmuş'')
          ) THEN
            UPDATE gm_s02.bard_countercharm_effects_2014
               SET status=''interrupted'',ended_at=clock_timestamp()
             WHERE id=v_countercharm.id AND status=''active'';
            CONTINUE;
          END IF;
          IF EXISTS (
            SELECT 1 FROM jsonb_array_elements(coalesce(v_countercharm_target.conditions,''[]''::jsonb)) c(value)
             WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',
               c.value->>''displayName'',c.value #>> ''{}'')) IN (''deafened'',''sağır'')
          ) THEN CONTINUE; END IF;
          IF v_countercharm.bard_member_id=v_member THEN
            v_mode:=''advantage''; EXIT;
          END IF;
          v_countercharm_distance:=public.s02_scene_grid_distance_v1(
            v_room.room_code,v_room.invite_key,v_room.gm_key,
            v_countercharm.bard_member_id::text,v_member::text);
          IF v_countercharm_distance->>''status''=''ok''
             AND coalesce((v_countercharm_distance->>''distance_feet'')::integer,999999)<=30 THEN
            v_mode:=''advantage''; EXIT;
          END IF;
        END LOOP;
      END IF;
    END IF;
';
  v_definition:=overlay(v_definition PLACING v_new FROM v_position FOR 0);

  -- Rage computes the final shared advantage/disadvantage mode after armor
  -- rules. Apply Countercharm only after that calculation so it cannot be lost.
  -- Preserve the existing shared advantage sources. Some S-02 deployments
  -- also fold Dodge's Dexterity-save advantage into this expression.
  v_old:=E'v_roll_mode:=CASE WHEN v_rage_strength_advantage AND v_armor_rule_disadvantage THEN ''normal''\n'
    || E'    WHEN v_rage_strength_advantage THEN ''advantage''\n'
    || E'    WHEN v_armor_rule_disadvantage THEN ''disadvantage'' ELSE ''normal'' END;';
  IF position(v_old IN v_definition)>0 THEN
    v_new:=v_old||E'\n  IF v_mode=''advantage'' THEN\n'
      || E'    IF v_roll_mode=''disadvantage'' THEN\n'
      || E'      v_roll_mode:=''normal''; v_countercharm_cancelled:=true;\n'
      || E'    ELSE\n'
      || E'      v_roll_mode:=''advantage'';\n'
      || E'    END IF;\n'
      || E'  END IF;';
  ELSE
    v_old:=E'v_roll_mode:=CASE WHEN (v_rage_strength_advantage OR v_dodge_dex_advantage) AND v_armor_rule_disadvantage THEN ''normal''\n'
      || E'    WHEN (v_rage_strength_advantage OR v_dodge_dex_advantage) THEN ''advantage''\n'
      || E'    WHEN v_armor_rule_disadvantage THEN ''disadvantage'' ELSE ''normal'' END;';
    v_new:=v_old||E'\n  IF v_mode=''advantage'' THEN\n'
      || E'    IF v_roll_mode=''disadvantage'' THEN\n'
      || E'      v_roll_mode:=''normal''; v_countercharm_cancelled:=true;\n'
      || E'    ELSE\n'
      || E'      v_roll_mode:=''advantage'';\n'
      || E'    END IF;\n'
      || E'  END IF;';
  END IF;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_FINAL_MODE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='case when (v_result->>''total'')::integer >= v_dc then ''BAŞARILI'' else ''BAŞARISIZ'' end);';
  v_new:='case when (v_result->>''total'')::integer >= v_dc then ''BAŞARILI'' else ''BAŞARISIZ'' end)'
    || E' || CASE WHEN v_mode=''advantage'' AND NOT v_countercharm_cancelled THEN '' · Karşıezgi avantajı'' '
    || E'WHEN v_countercharm_cancelled THEN '' · Karşıezgi zırh dezavantajıyla dengelendi'' ELSE '''' END;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_ROLL_LOG_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='''dc'',v_dc,''request_kind'',p_request_kind,''roll_message'',v_log_text';
  IF position(v_old IN v_definition)>0 THEN
    v_new:='''dc'',v_dc,''request_kind'',p_request_kind,''roll_message'',v_log_text,'
      || E' ''countercharm_condition'',v_condition,'
      || E' ''countercharm_applied'',(v_mode=''advantage'' AND NOT v_countercharm_cancelled),'
      || E' ''countercharm_was_cancelled'',v_countercharm_cancelled';
  ELSE
    -- Live S-02 adds save/advantage metadata between request_kind and
    -- roll_message; inject directly after roll_message to preserve it.
    v_old:='''roll_message'',v_log_text,';
    v_new:=v_old
      || E'\n    ''countercharm_condition'',v_condition,'
      || E'\n    ''countercharm_applied'',(v_mode=''advantage'' AND NOT v_countercharm_cancelled),'
      || E'\n    ''countercharm_was_cancelled'',v_countercharm_cancelled,';
  END IF;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_COUNTERCHARM_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END
$patch_bard_countercharm_rolls$;

COMMENT ON FUNCTION public.s02_bard_countercharm_v1(text,text,uuid)
  IS 'D&D 5e 2014 Countercharm: action, advantage on marked charmed/frightened saves for hearing allies within 30 feet through end of Bard next turn.';
NOTIFY pgrst,'reload schema';
COMMIT;
