-- D&D 5e 2014 Fighter Indomitable on automated death saving throws.
-- Failed death saves remain provisional until the player chooses to reroll or accept.
BEGIN;

CREATE TABLE gm_death2014.indomitable_death_save_pending_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  event_id uuid NOT NULL,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  turn_id text NOT NULL,
  before_state jsonb NOT NULL CHECK (jsonb_typeof(before_state)='object'),
  before_conditions jsonb NOT NULL CHECK (jsonb_typeof(before_conditions)='array'),
  added_unconscious boolean NOT NULL,
  original_die integer NOT NULL CHECK (original_die BETWEEN 1 AND 9),
  delay_hours integer NOT NULL CHECK (delay_hours BETWEEN 1 AND 4),
  clock_seconds bigint NOT NULL CHECK (clock_seconds>=0),
  source_revision bigint NOT NULL,
  maximum_uses integer NOT NULL CHECK (maximum_uses BETWEEN 1 AND 3),
  uses_remaining integer NOT NULL CHECK (uses_remaining BETWEEN 1 AND 3),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,event_id),
  UNIQUE(room_id,member_id,turn_id),
  FOREIGN KEY(room_id,event_id)
    REFERENCES gm_death2014.events(room_id,event_id) ON DELETE CASCADE
);
ALTER TABLE gm_death2014.indomitable_death_save_pending_2014 OWNER TO postgres;
ALTER TABLE gm_death2014.indomitable_death_save_pending_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_death2014.indomitable_death_save_pending_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE gm_death2014.indomitable_death_save_receipts_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  event_id uuid NOT NULL,
  request_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id),
  UNIQUE(room_id,member_id,event_id),
  FOREIGN KEY(room_id,event_id)
    REFERENCES gm_death2014.events(room_id,event_id) ON DELETE CASCADE
);
ALTER TABLE gm_death2014.indomitable_death_save_receipts_2014 OWNER TO postgres;
ALTER TABLE gm_death2014.indomitable_death_save_receipts_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_death2014.indomitable_death_save_receipts_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_death2014.apply_v5(
  p_room_id uuid,p_member_id uuid,p_event_id uuid,p_request jsonb,p_turn_id text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $$
DECLARE
  v_character jsonb;
  v_state gm_death2014.states%ROWTYPE;
  v_old_state jsonb;
  v_next jsonb;
  v_event gm_death2014.events%ROWTYPE;
  v_effect jsonb;
  v_kind text:=p_request->>'kind';
  v_previous_death text;
  v_previous_combat text;
  v_conditions jsonb;
  v_added_unconscious boolean;
  v_before_hp integer;
  v_before_temp_hp integer;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_encounter_id uuid;
  v_fighter_level integer;
  v_max_uses integer;
  v_uses_remaining integer;
  v_initial_die integer;
  v_delay_hours integer;
  v_now_seconds bigint;
  v_pending_result jsonb;
BEGIN
  IF p_event_id IS NULL OR v_kind NOT IN ('damage','death_save') THEN
    RAISE EXCEPTION 'V5_DEATH_EVENT_INVALID';
  END IF;

  SELECT * INTO v_event FROM gm_death2014.events
   WHERE room_id=p_room_id AND event_id=p_event_id;
  IF FOUND THEN
    IF v_event.member_id<>p_member_id OR v_event.request IS DISTINCT FROM p_request
       OR v_event.turn_id IS DISTINCT FROM p_turn_id THEN
      RAISE EXCEPTION 'V5_DEATH_EVENT_IDEMPOTENCY_CONFLICT';
    END IF;
    RETURN v_event.result;
  END IF;

  IF v_kind='death_save' THEN
    IF p_turn_id IS NULL OR EXISTS (
      SELECT 1 FROM gm_death2014.events
       WHERE room_id=p_room_id AND member_id=p_member_id
         AND kind='death_save' AND turn_id=p_turn_id
    ) THEN
      SELECT * INTO v_event FROM gm_death2014.events
       WHERE room_id=p_room_id AND member_id=p_member_id
         AND kind='death_save' AND turn_id=p_turn_id;
      IF FOUND THEN RETURN v_event.result; END IF;
      RAISE EXCEPTION 'V5_DEATH_SAVE_TURN_INVALID';
    END IF;
  END IF;

  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=p_member_id AND room_id=p_room_id AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_DEATH_PLAYER_NOT_FOUND'; END IF;

  INSERT INTO gm_death2014.states(room_id,member_id,status,successes,failures)
  VALUES (p_room_id,p_member_id,
    CASE WHEN coalesce((p_request->>'_v5_before_hp')::integer,0)>0 THEN 'active' ELSE 'dying' END,0,0)
  ON CONFLICT(member_id) DO NOTHING;

  SELECT * INTO v_state FROM gm_death2014.states
   WHERE room_id=p_room_id AND member_id=p_member_id
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_DEATH_STATE_NOT_FOUND'; END IF;
  IF v_state.status='dead' THEN
    RETURN jsonb_build_object('status','dead','member_id',p_member_id);
  END IF;

  v_old_state:=gm_death2014.current_state(p_room_id,p_member_id);
  IF v_kind='damage' THEN
    IF coalesce(p_request->>'_v5_before_hp','') !~ '^[0-9]{1,6}$'
       OR coalesce(p_request->>'_v5_before_temp_hp','') !~ '^[0-9]{1,6}$'
       OR coalesce(p_request->>'amount','') !~ '^[0-9]{1,6}$'
       OR jsonb_typeof(p_request->'critical') IS DISTINCT FROM 'boolean' THEN
      RAISE EXCEPTION 'V5_DEATH_DAMAGE_SNAPSHOT_INVALID';
    END IF;
    v_before_hp:=(p_request->>'_v5_before_hp')::integer;
    v_before_temp_hp:=(p_request->>'_v5_before_temp_hp')::integer;
    v_old_state:=jsonb_set(jsonb_set(v_old_state,'{hp}',to_jsonb(v_before_hp),true),
      '{tempHp}',to_jsonb(v_before_temp_hp),true);
    IF v_state.status='active' AND v_before_hp=0 THEN
      UPDATE gm_death2014.states
         SET status='dying',successes=0,failures=0,revive_at=NULL,revision=revision+1
       WHERE room_id=p_room_id AND member_id=p_member_id;
      SELECT * INTO v_state FROM gm_death2014.states
       WHERE room_id=p_room_id AND member_id=p_member_id FOR UPDATE;
      v_old_state:=v_old_state||jsonb_build_object('status','dying','successes',0,'failures',0,'reviveAt',NULL);
    END IF;
  END IF;

  v_now_seconds:=gm_death2014.clock(p_room_id);
  v_delay_hours:=gm_death2014.die(4);
  v_effect:=(p_request-'_v5_before_hp'-'_v5_before_temp_hp')
    ||jsonb_build_object('now',v_now_seconds,'delay_hours',v_delay_hours);
  IF v_kind='death_save' THEN
    v_initial_die:=gm_death2014.die(20);
    v_effect:=v_effect||jsonb_build_object('die',v_initial_die);

    -- A failed death saving throw is eligible for the Fighter's 2014
    -- Indomitable feature. Hold the failure until the player chooses; do not
    -- increment failures or kill the character before the choice.
    IF v_initial_die<10 THEN
      SELECT * INTO v_binding FROM gm_s02.bindings
       WHERE room_id=p_room_id AND member_id=p_member_id
       FOR UPDATE;
      IF FOUND
         AND v_binding.approved_sheet IS NOT NULL
         AND v_binding.approved_revision IS NOT DISTINCT FROM v_binding.revision
         AND gm_s02.character_roll_signature(v_character)
              IS NOT DISTINCT FROM gm_s02.character_roll_signature(v_binding.approved_sheet) THEN
        v_fighter_level:=gm_s02.fighter_action_surge_level_2014(v_binding.approved_sheet);
        v_max_uses:=gm_s02.fighter_indomitable_uses_2014(v_fighter_level);
        IF v_max_uses>0 THEN
          SELECT * INTO v_resource FROM gm_s02.class_feature_resources
           WHERE room_id=p_room_id AND member_id=p_member_id
             AND feature_key='fighter_indomitable'
           FOR UPDATE;
          IF FOUND THEN
            IF v_resource.source_revision IS NOT DISTINCT FROM v_binding.revision
               AND v_resource.reset_kind='long_rest'
               AND v_resource.maximum_uses=v_max_uses THEN
              v_uses_remaining:=v_resource.uses_remaining;
            END IF;
          ELSE
            v_uses_remaining:=coalesce(
              CASE WHEN coalesce(v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}','')
                           ~ '^[0-9]{1,2}

  v_conditions:=coalesce(v_character->'conditions','[]'::jsonb);
  IF jsonb_typeof(v_conditions) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'V5_DEATH_CONDITIONS_INVALID';
  END IF;
  v_added_unconscious:=v_state.added_unconscious;

  IF v_next->>'status' IN ('dying','stable') THEN
    IF NOT EXISTS (
      SELECT 1 FROM jsonb_array_elements(v_conditions) AS condition(value)
       WHERE condition.value IS NOT DISTINCT FROM '"Bilinçsiz"'::jsonb
          OR (jsonb_typeof(condition.value)='object'
            AND lower(coalesce(condition.value->>'condition_id',
              condition.value->>'conditionId',''))='unconscious')
          OR lower(coalesce(condition.value #>> '{}','')) IN ('bilinçsiz','baygın','unconscious')
    ) THEN
      v_conditions:=v_conditions||jsonb_build_array(jsonb_build_object(
        'id','death2014:'||p_event_id::text,
        'condition_id','unconscious',
        'applied_by','gm-death2014',
        'applied_at_round',1
      ));
      v_added_unconscious:=true;
    END IF;
  ELSIF v_added_unconscious THEN
    SELECT coalesce(jsonb_agg(condition.value ORDER BY condition.ordinality),'[]'::jsonb)
      INTO v_conditions
      FROM jsonb_array_elements(v_conditions) WITH ORDINALITY AS condition(value,ordinality)
     WHERE condition.value IS DISTINCT FROM '"Bilinçsiz"'::jsonb
       AND NOT (jsonb_typeof(condition.value)='object'
         AND condition.value->>'applied_by'='gm-death2014'
         AND lower(coalesce(condition.value->>'condition_id',
           condition.value->>'conditionId',''))='unconscious');
    v_added_unconscious:=false;
  END IF;

  v_previous_death:=current_setting('gm_death2014.applying',true);
  v_previous_combat:=current_setting('gm_combat.hp_write_authorized',true);
  PERFORM set_config('gm_death2014.applying','on',true);
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(
         jsonb_set(coalesce(character,'{}'::jsonb),'{hp}',v_next->'hp',true),
         '{tempHp}',v_next->'tempHp',true
       ),
       '{conditions}',v_conditions,true
     )
   WHERE id=p_member_id AND room_id=p_room_id AND role='player'
   RETURNING character INTO v_character;
  PERFORM set_config('gm_death2014.applying',coalesce(nullif(v_previous_death,''),'off'),true);
  PERFORM set_config('gm_combat.hp_write_authorized',coalesce(nullif(v_previous_combat,''),'off'),true);

  UPDATE gm_death2014.states
     SET status=v_next->>'status',
         successes=(v_next->>'successes')::integer,
         failures=(v_next->>'failures')::integer,
         revive_at=(v_next->>'reviveAt')::bigint,
         added_unconscious=v_added_unconscious,
         revision=revision+1
   WHERE room_id=p_room_id AND member_id=p_member_id;

  v_next:=gm_death2014.current_state(p_room_id,p_member_id)
    ||jsonb_build_object('eventId',p_event_id,'kind',v_kind);
  IF v_kind='death_save' THEN
    v_next:=v_next||jsonb_build_object('die',v_effect->'die');
  END IF;
  INSERT INTO gm_death2014.events(room_id,member_id,event_id,kind,turn_id,request,result)
  VALUES(p_room_id,p_member_id,p_event_id,v_kind,p_turn_id,p_request,v_next);
  RETURN v_next;
END;
$$;
                THEN (v_binding.approved_sheet #>> '{classResources,fighter.indomitable,current}')::integer END,
              v_max_uses
            );
            IF v_uses_remaining BETWEEN 0 AND v_max_uses THEN
              INSERT INTO gm_s02.class_feature_resources(
                room_id,member_id,feature_key,maximum_uses,uses_remaining,
                reset_kind,source_revision
              ) VALUES(
                p_room_id,p_member_id,'fighter_indomitable',v_max_uses,
                v_uses_remaining,'long_rest',v_binding.revision
              ) ON CONFLICT(room_id,member_id,feature_key) DO NOTHING;
            END IF;
          END IF;

          IF coalesce(v_uses_remaining,0)>0 THEN
            SELECT encounter_id INTO v_encounter_id FROM gm_combat.encounters
             WHERE room_id=p_room_id AND status='active'
             ORDER BY updated_at DESC LIMIT 1;
            IF v_encounter_id IS NOT NULL THEN
              v_pending_result:=gm_death2014.current_state(p_room_id,p_member_id)
                ||jsonb_build_object(
                  'status','reroll_available',
                  'eventId',p_event_id,
                  'kind','death_save',
                  'die',v_initial_die,
                  'original_die',v_initial_die,
                  'fighter_indomitable_reroll_available',true,
                  'fighter_indomitable_uses_remaining',v_uses_remaining,
                  'fighter_indomitable',jsonb_build_object(
                    'feature_key','fighter_indomitable',
                    'original_die',v_initial_die,
                    'uses_spent',0,
                    'uses_remaining',v_uses_remaining,
                    'decision','pending'
                  )
                );
              INSERT INTO gm_death2014.events(
                room_id,member_id,event_id,kind,turn_id,request,result
              ) VALUES(
                p_room_id,p_member_id,p_event_id,'death_save',p_turn_id,
                p_request,v_pending_result
              );
              INSERT INTO gm_death2014.indomitable_death_save_pending_2014(
                room_id,member_id,event_id,encounter_id,turn_id,
                before_state,before_conditions,added_unconscious,
                original_die,delay_hours,clock_seconds,source_revision,
                maximum_uses,uses_remaining
              ) VALUES(
                p_room_id,p_member_id,p_event_id,v_encounter_id,p_turn_id,
                v_old_state,coalesce(v_character->'conditions','[]'::jsonb),
                v_state.added_unconscious,v_initial_die,v_delay_hours,
                v_now_seconds,v_binding.revision,v_max_uses,v_uses_remaining
              );
              RETURN v_pending_result;
            END IF;
          END IF;
        END IF;
      END IF;
    END IF;
  END IF;
  v_next:=gm_death2014.reduce(v_old_state,v_effect);

  v_conditions:=coalesce(v_character->'conditions','[]'::jsonb);
  IF jsonb_typeof(v_conditions) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'V5_DEATH_CONDITIONS_INVALID';
  END IF;
  v_added_unconscious:=v_state.added_unconscious;

  IF v_next->>'status' IN ('dying','stable') THEN
    IF NOT EXISTS (
      SELECT 1 FROM jsonb_array_elements(v_conditions) AS condition(value)
       WHERE condition.value IS NOT DISTINCT FROM '"Bilinçsiz"'::jsonb
          OR (jsonb_typeof(condition.value)='object'
            AND lower(coalesce(condition.value->>'condition_id',
              condition.value->>'conditionId',''))='unconscious')
          OR lower(coalesce(condition.value #>> '{}','')) IN ('bilinçsiz','baygın','unconscious')
    ) THEN
      v_conditions:=v_conditions||jsonb_build_array(jsonb_build_object(
        'id','death2014:'||p_event_id::text,
        'condition_id','unconscious',
        'applied_by','gm-death2014',
        'applied_at_round',1
      ));
      v_added_unconscious:=true;
    END IF;
  ELSIF v_added_unconscious THEN
    SELECT coalesce(jsonb_agg(condition.value ORDER BY condition.ordinality),'[]'::jsonb)
      INTO v_conditions
      FROM jsonb_array_elements(v_conditions) WITH ORDINALITY AS condition(value,ordinality)
     WHERE condition.value IS DISTINCT FROM '"Bilinçsiz"'::jsonb
       AND NOT (jsonb_typeof(condition.value)='object'
         AND condition.value->>'applied_by'='gm-death2014'
         AND lower(coalesce(condition.value->>'condition_id',
           condition.value->>'conditionId',''))='unconscious');
    v_added_unconscious:=false;
  END IF;

  v_previous_death:=current_setting('gm_death2014.applying',true);
  v_previous_combat:=current_setting('gm_combat.hp_write_authorized',true);
  PERFORM set_config('gm_death2014.applying','on',true);
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players
     SET character=jsonb_set(
       jsonb_set(
         jsonb_set(coalesce(character,'{}'::jsonb),'{hp}',v_next->'hp',true),
         '{tempHp}',v_next->'tempHp',true
       ),
       '{conditions}',v_conditions,true
     )
   WHERE id=p_member_id AND room_id=p_room_id AND role='player'
   RETURNING character INTO v_character;
  PERFORM set_config('gm_death2014.applying',coalesce(nullif(v_previous_death,''),'off'),true);
  PERFORM set_config('gm_combat.hp_write_authorized',coalesce(nullif(v_previous_combat,''),'off'),true);

  UPDATE gm_death2014.states
     SET status=v_next->>'status',
         successes=(v_next->>'successes')::integer,
         failures=(v_next->>'failures')::integer,
         revive_at=(v_next->>'reviveAt')::bigint,
         added_unconscious=v_added_unconscious,
         revision=revision+1
   WHERE room_id=p_room_id AND member_id=p_member_id;

  v_next:=gm_death2014.current_state(p_room_id,p_member_id)
    ||jsonb_build_object('eventId',p_event_id,'kind',v_kind);
  IF v_kind='death_save' THEN
    v_next:=v_next||jsonb_build_object('die',v_effect->'die');
  END IF;
  INSERT INTO gm_death2014.events(room_id,member_id,event_id,kind,turn_id,request,result)
  VALUES(p_room_id,p_member_id,p_event_id,v_kind,p_turn_id,p_request,v_next);
  RETURN v_next;
END;
$$;

CREATE OR REPLACE FUNCTION gm_death2014.v5_domain_event_bridge_2014()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $$
DECLARE
  v_effect jsonb;
  v_actor_id uuid;
  v_before_hp integer;
  v_before_temp integer;
  v_after_hp integer;
  v_damage integer;
  v_request jsonb;
  v_turn_id text;
  v_state gm_death2014.states%ROWTYPE;
  v_pending gm_death2014.indomitable_death_save_pending_2014%ROWTYPE;
BEGIN
  IF NEW.event_type='combat.damage.applied' THEN
    v_effect:=NEW.payload->'effect';
    IF coalesce(v_effect->>'actor_type','')<>'player'
       OR coalesce(v_effect->>'target_actor_id','') !~
         '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       OR coalesce(v_effect->>'final_damage','') !~ '^[1-9][0-9]{0,8}$'
       OR coalesce(v_effect #>> '{after,hp}','') !~ '^[0-9]{1,6}$'
       OR coalesce(v_effect #>> '{before,hp}','') !~ '^[0-9]{1,6}$'
       OR coalesce(v_effect #>> '{before,temporary_hp}','') !~ '^[0-9]{1,6}$' THEN
      RETURN NEW;
    END IF;
    v_after_hp:=(v_effect #>> '{after,hp}')::integer;
    IF v_after_hp>0 THEN RETURN NEW; END IF;
    v_actor_id:=(v_effect->>'target_actor_id')::uuid;
    v_before_hp:=(v_effect #>> '{before,hp}')::integer;
    v_before_temp:=(v_effect #>> '{before,temporary_hp}')::integer;
    v_damage:=(v_effect->>'final_damage')::integer;

    SELECT * INTO v_pending FROM gm_death2014.indomitable_death_save_pending_2014
     WHERE room_id=NEW.room_id AND member_id=v_actor_id
     FOR UPDATE;
    IF FOUND THEN
      PERFORM gm_death2014.finalize_indomitable_death_save_2014(
        NEW.room_id,v_actor_id,v_pending.event_id,false,NULL
      );
    END IF;

    INSERT INTO gm_death2014.states(room_id,member_id,status,successes,failures)
    VALUES(NEW.room_id,v_actor_id,
      CASE WHEN v_before_hp>0 THEN 'active' ELSE 'dying' END,0,0)
    ON CONFLICT(member_id) DO NOTHING;

    SELECT * INTO v_state FROM gm_death2014.states
     WHERE room_id=NEW.room_id AND member_id=v_actor_id FOR UPDATE;
    IF NOT FOUND OR v_state.status='dead' THEN RETURN NEW; END IF;

    v_request:=jsonb_build_object(
      'kind','damage',
      'amount',v_damage,
      'critical',coalesce((v_effect->>'critical')::boolean,false),
      '_v5_before_hp',v_before_hp,
      '_v5_before_temp_hp',v_before_temp
    );
    PERFORM gm_death2014.apply_v5(NEW.room_id,v_actor_id,NEW.event_id,v_request,NULL);
    PERFORM gm_death2014.sync_v5_projection(NEW.room_id,NEW.aggregate_id,v_actor_id);
    RETURN NEW;
  END IF;

  IF NEW.event_type='combat.turn_advanced' THEN
    v_turn_id:=nullif(NEW.payload->>'turn_id','');
    IF v_turn_id IS NULL THEN RETURN NEW; END IF;

    -- An unresolved choice belongs to the previous turn. Accepting its failed
    -- roll on turn advance prevents a pending prompt from blocking combat.
    FOR v_pending IN
      SELECT * FROM gm_death2014.indomitable_death_save_pending_2014
       WHERE room_id=NEW.room_id AND turn_id IS DISTINCT FROM v_turn_id
       ORDER BY created_at
       FOR UPDATE
    LOOP
      PERFORM gm_death2014.finalize_indomitable_death_save_2014(
        NEW.room_id,v_pending.member_id,v_pending.event_id,false,NULL
      );
    END LOOP;

    -- NPC actor IDs are stable strings; only UUID player IDs may own death saves.
    IF coalesce(NEW.payload->>'current_actor_id','') !~
         '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       OR v_turn_id IS NULL THEN
      RETURN NEW;
    END IF;
    v_actor_id:=(NEW.payload->>'current_actor_id')::uuid;

    SELECT * INTO v_state FROM gm_death2014.states
     WHERE room_id=NEW.room_id AND member_id=v_actor_id AND status='dying'
     FOR UPDATE;
    IF NOT FOUND THEN RETURN NEW; END IF;

    PERFORM gm_death2014.apply_v5(
      NEW.room_id,v_actor_id,NEW.event_id,
      jsonb_build_object('kind','death_save'),v_turn_id
    );
    PERFORM gm_death2014.sync_v5_projection(NEW.room_id,NEW.aggregate_id,v_actor_id);
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION gm_death2014.finalize_indomitable_death_save_2014(
  p_room_id uuid,p_member_id uuid,p_event_id uuid,p_use_indomitable boolean,
  p_request_id uuid DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_death2014
AS $function$
DECLARE
  v_player public.dnd_players%ROWTYPE;
  v_state gm_death2014.states%ROWTYPE;
  v_pending gm_death2014.indomitable_death_save_pending_2014%ROWTYPE;
  v_event gm_death2014.events%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_receipt gm_death2014.indomitable_death_save_receipts_2014%ROWTYPE;
  v_digest text;
  v_character jsonb;
  v_next jsonb;
  v_conditions jsonb;
  v_added_unconscious boolean;
  v_now_death text;
  v_now_combat text;
  v_die integer;
  v_uses_remaining integer;
  v_fighter_level integer;
  v_max_uses integer;
  v_new_uses integer;
  v_encounter_revision bigint;
  v_turn_no integer;
  v_result jsonb;
  v_message text;
BEGIN
  IF p_room_id IS NULL OR p_member_id IS NULL OR p_event_id IS NULL
     OR p_use_indomitable IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEATH_INDOMITABLE_INPUT_INVALID');
  END IF;
  v_digest:='sha256:'||encode(sha256(convert_to(
    p_room_id::text||':'||p_member_id::text||':'||p_event_id::text||':'||
    p_use_indomitable::text||':death_save_indomitable_2014','UTF8')),'hex');

  IF p_request_id IS NOT NULL THEN
    SELECT * INTO v_receipt FROM gm_death2014.indomitable_death_save_receipts_2014
     WHERE room_id=p_room_id AND member_id=p_member_id AND request_id=p_request_id
     FOR UPDATE;
    IF FOUND THEN
      IF v_receipt.request_digest IS DISTINCT FROM v_digest THEN
        RETURN jsonb_build_object('status','conflict','error_code','DEATH_INDOMITABLE_IDEMPOTENCY_KEY_REUSE');
      END IF;
      RETURN v_receipt.result||jsonb_build_object('idempotent_replay',true);
    END IF;
  END IF;

  SELECT * INTO v_event FROM gm_death2014.events
   WHERE room_id=p_room_id AND event_id=p_event_id FOR UPDATE;
  IF NOT FOUND OR v_event.member_id IS DISTINCT FROM p_member_id OR v_event.kind<>'death_save' THEN
    RETURN jsonb_build_object('status','not_found','error_code','DEATH_INDOMITABLE_EVENT_NOT_FOUND');
  END IF;

  SELECT * INTO v_receipt FROM gm_death2014.indomitable_death_save_receipts_2014
   WHERE room_id=p_room_id AND member_id=p_member_id AND event_id=p_event_id
   FOR UPDATE;
  IF FOUND THEN
    RETURN v_receipt.result||jsonb_build_object('idempotent_replay',true);
  END IF;

  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=p_member_id AND room_id=p_room_id AND role='player' FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found','error_code','DEATH_INDOMITABLE_PLAYER_NOT_FOUND'); END IF;

  SELECT * INTO v_state FROM gm_death2014.states
   WHERE room_id=p_room_id AND member_id=p_member_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','stale','error_code','DEATH_INDOMITABLE_STATE_NOT_FOUND'); END IF;

  SELECT * INTO v_pending FROM gm_death2014.indomitable_death_save_pending_2014
   WHERE room_id=p_room_id AND member_id=p_member_id AND event_id=p_event_id
   FOR UPDATE;
  IF NOT FOUND OR v_event.result->>'status'<>'reroll_available' THEN
    RETURN v_event.result||jsonb_build_object('status','stale','error_code','DEATH_INDOMITABLE_DECISION_NOT_PENDING');
  END IF;

  v_die:=v_pending.original_die;
  v_uses_remaining:=v_pending.uses_remaining;

  IF p_use_indomitable THEN
    SELECT * INTO v_binding FROM gm_s02.bindings
     WHERE room_id=p_room_id AND member_id=p_member_id FOR UPDATE;
    IF NOT FOUND OR v_binding.approved_sheet IS NULL
       OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
       OR v_binding.revision IS DISTINCT FROM v_pending.source_revision
       OR gm_s02.character_roll_signature(v_player.character)
            IS DISTINCT FROM gm_s02.character_roll_signature(v_binding.approved_sheet) THEN
      RETURN jsonb_build_object('status','rejected','error_code','DEATH_INDOMITABLE_APPROVED_SHEET_STALE');
    END IF;
    v_fighter_level:=gm_s02.fighter_action_surge_level_2014(v_binding.approved_sheet);
    v_max_uses:=gm_s02.fighter_indomitable_uses_2014(v_fighter_level);
    SELECT * INTO v_resource FROM gm_s02.class_feature_resources
     WHERE room_id=p_room_id AND member_id=p_member_id AND feature_key='fighter_indomitable'
     FOR UPDATE;
    IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
       OR v_resource.reset_kind IS DISTINCT FROM 'long_rest'
       OR v_resource.maximum_uses IS DISTINCT FROM v_max_uses
       OR v_resource.uses_remaining<1 THEN
      RETURN jsonb_build_object('status','rejected','error_code','DEATH_INDOMITABLE_NO_USES');
    END IF;
    v_die:=gm_death2014.die(20);
    v_uses_remaining:=v_resource.uses_remaining-1;
    UPDATE gm_s02.class_feature_resources SET uses_remaining=v_uses_remaining,
      updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND member_id=p_member_id AND feature_key='fighter_indomitable';
    v_character:=v_player.character;
    v_character:=jsonb_set(v_character,'{classResources}',
      coalesce(v_character->'classResources','{}'::jsonb)||
        jsonb_build_object('fighter.indomitable',jsonb_build_object(
          'max',v_max_uses,'current',v_uses_remaining,'recharge','long_rest')),true);
  ELSE
    v_character:=v_player.character;
  END IF;

  v_next:=gm_death2014.reduce(v_pending.before_state,
    jsonb_build_object('kind','death_save','die',v_die,
      'now',v_pending.clock_seconds,'delay_hours',v_pending.delay_hours));

  v_conditions:=CASE WHEN p_use_indomitable THEN coalesce(v_pending.before_conditions,'[]'::jsonb)
    ELSE coalesce(v_pending.before_conditions,'[]'::jsonb) END;
  IF jsonb_typeof(v_conditions) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'DEATH_INDOMITABLE_CONDITIONS_INVALID';
  END IF;
  v_added_unconscious:=v_pending.added_unconscious;

  IF v_next->>'status' IN ('dying','stable') THEN
    IF NOT EXISTS (
      SELECT 1 FROM jsonb_array_elements(v_conditions) AS condition(value)
       WHERE condition.value IS NOT DISTINCT FROM '"Bilinçsiz"'::jsonb
          OR (jsonb_typeof(condition.value)='object'
            AND lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',''))='unconscious')
          OR lower(coalesce(condition.value #>> '{}','')) IN ('bilinçsiz','baygın','unconscious')
    ) THEN
      v_conditions:=v_conditions||jsonb_build_array(jsonb_build_object(
        'id','death2014:'||p_event_id::text,'condition_id','unconscious',
        'applied_by','gm-death2014','applied_at_round',1));
      v_added_unconscious:=true;
    END IF;
  ELSIF v_added_unconscious THEN
    SELECT coalesce(jsonb_agg(condition.value ORDER BY condition.ordinality),'[]'::jsonb)
      INTO v_conditions
      FROM jsonb_array_elements(v_conditions) WITH ORDINALITY AS condition(value,ordinality)
     WHERE condition.value IS DISTINCT FROM '"Bilinçsiz"'::jsonb
       AND NOT (jsonb_typeof(condition.value)='object'
         AND condition.value->>'applied_by'='gm-death2014'
         AND lower(coalesce(condition.value->>'condition_id',condition.value->>'conditionId',''))='unconscious');
    v_added_unconscious:=false;
  END IF;

  v_character:=v_character||jsonb_build_object(
    'hp',v_next->'hp','tempHp',v_next->'tempHp','conditions',v_conditions);
  v_now_death:=current_setting('gm_death2014.applying',true);
  v_now_combat:=current_setting('gm_combat.hp_write_authorized',true);
  PERFORM set_config('gm_death2014.applying','on',true);
  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=p_member_id AND room_id=p_room_id AND role='player';
  PERFORM set_config('gm_death2014.applying',coalesce(nullif(v_now_death,''),'off'),true);
  PERFORM set_config('gm_combat.hp_write_authorized',coalesce(nullif(v_now_combat,''),'off'),true);

  UPDATE gm_death2014.states SET
    status=v_next->>'status',successes=(v_next->>'successes')::integer,
    failures=(v_next->>'failures')::integer,revive_at=(v_next->>'reviveAt')::bigint,
    added_unconscious=v_added_unconscious,revision=revision+1
   WHERE room_id=p_room_id AND member_id=p_member_id;

  PERFORM gm_death2014.sync_v5_projection(p_room_id,v_pending.encounter_id,p_member_id);
  IF p_use_indomitable THEN
    UPDATE gm_s02.class_feature_resources SET source_revision=(
      SELECT revision FROM gm_s02.bindings WHERE room_id=p_room_id AND member_id=p_member_id
    ) WHERE room_id=p_room_id AND member_id=p_member_id AND feature_key='fighter_indomitable';
    UPDATE gm_combat.combatant_states SET
      resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),'{fighter_indomitable}',
        jsonb_build_object('current',v_uses_remaining,'maximum',v_max_uses,
          'recharge','long_rest','last_spent_turn_id',NULL),true),
      updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND encounter_id=v_pending.encounter_id AND actor_id=p_member_id::text;
  END IF;

  v_result:=gm_death2014.current_state(p_room_id,p_member_id)||
    jsonb_build_object(
      'eventId',p_event_id,'kind','death_save','die',v_die,
      'original_die',v_pending.original_die,
      'fighter_indomitable_reroll_available',false,
      'fighter_indomitable_decision',CASE WHEN p_use_indomitable THEN 'rerolled' ELSE 'accepted_failure' END,
      'fighter_indomitable',jsonb_build_object(
        'feature_key','fighter_indomitable',
        'reroll_die',CASE WHEN p_use_indomitable THEN v_die ELSE NULL END,
        'uses_spent',CASE WHEN p_use_indomitable THEN 1 ELSE 0 END,
        'uses_remaining',v_uses_remaining,
        'decision',CASE WHEN p_use_indomitable THEN 'rerolled' ELSE 'accepted_failure' END
      )
    );

  UPDATE gm_death2014.events SET result=v_result
   WHERE room_id=p_room_id AND event_id=p_event_id;
  DELETE FROM gm_death2014.indomitable_death_save_pending_2014
   WHERE room_id=p_room_id AND member_id=p_member_id AND event_id=p_event_id;

  SELECT turn_no INTO v_turn_no FROM public.dnd_rooms WHERE id=p_room_id;
  v_message:=format('Yılmaz · Ölüm kurtarışı · İlk zar %s · Son zar %s · %s · %s kullanım harcandı',
    v_pending.original_die,v_die,
    CASE WHEN v_next->>'status'='active' THEN 'KARAKTER BİLİNCİNİ KAZANDI'
      WHEN v_next->>'status'='stable' THEN 'KARAKTER DENGELENDİ'
      WHEN v_next->>'status'='dead' THEN 'KARAKTER ÖLDÜ'
      ELSE 'ÖLÜM KURTARIŞI BAŞARISIZ' END,
    CASE WHEN p_use_indomitable THEN '1' ELSE '0' END);
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(p_room_id,v_turn_no,p_member_id,'roll',v_message,'party');

  IF p_request_id IS NOT NULL THEN
    INSERT INTO gm_death2014.indomitable_death_save_receipts_2014(
      room_id,member_id,event_id,request_id,request_digest,result
    ) VALUES(p_room_id,p_member_id,p_event_id,p_request_id,v_digest,v_result)
    ON CONFLICT(room_id,member_id,request_id) DO NOTHING;
  END IF;
  RETURN v_result;
END;
$function$;
ALTER FUNCTION gm_death2014.finalize_indomitable_death_save_2014(uuid,uuid,uuid,boolean,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_death2014.finalize_indomitable_death_save_2014(uuid,uuid,uuid,boolean,uuid)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.death2014_indomitable_decide(
  p_code text,p_turn text,p_request_id uuid,p_use_indomitable boolean
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_death2014
AS $function$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_pending gm_death2014.indomitable_death_save_pending_2014%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR p_request_id IS NULL OR p_use_indomitable IS NULL
     OR nullif(btrim(p_turn),'') IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEATH_INDOMITABLE_INPUT_INVALID');
  END IF;
  SELECT * INTO v_room FROM public.dnd_rooms
   WHERE room_code=upper(btrim(p_code)) FOR SHARE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','rejected','error_code','DEATH_INDOMITABLE_ROOM_INVALID'); END IF;
  v_member:=gm_s02.member(v_room.id);
  IF v_member IS NULL OR gm_s02.uid() IS DISTINCT FROM auth.uid() THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEATH_INDOMITABLE_PLAYER_BINDING_INVALID');
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(
    'death2014-indomitable:'||v_room.id::text||':'||v_member::text||':'||p_turn,0));
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
   ORDER BY updated_at DESC LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','stale','error_code','DEATH_INDOMITABLE_NO_ACTIVE_ENCOUNTER'); END IF;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
   ORDER BY updated_at DESC LIMIT 1 FOR UPDATE;
  IF NOT FOUND OR v_turn.actor_id IS DISTINCT FROM v_member::text
     OR v_turn.turn_id::text IS DISTINCT FROM p_turn THEN
    RETURN jsonb_build_object('status','stale','error_code','DEATH_INDOMITABLE_NOT_CURRENT_TURN');
  END IF;
  SELECT * INTO v_pending FROM gm_death2014.indomitable_death_save_pending_2014
   WHERE room_id=v_room.id AND member_id=v_member AND turn_id=p_turn FOR UPDATE;
  IF NOT FOUND OR v_pending.encounter_id IS DISTINCT FROM v_encounter.encounter_id
     OR v_pending.turn_id IS DISTINCT FROM p_turn
     OR v_pending.source_revision IS NULL THEN
    RETURN jsonb_build_object('status','stale','error_code','DEATH_INDOMITABLE_DECISION_NOT_PENDING');
  END IF;
  RETURN gm_death2014.finalize_indomitable_death_save_2014(
    v_room.id,v_member,v_pending.event_id,p_use_indomitable,p_request_id);
END;
$function$;
ALTER FUNCTION public.death2014_indomitable_decide(text,text,uuid,boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.death2014_indomitable_decide(text,text,uuid,boolean)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.death2014_indomitable_decide(text,text,uuid,boolean)
  TO authenticated;

-- The death-save engine is a separate authority: resolve pending choices before
-- a later turn or a new damage event can mutate that character's state.
ALTER FUNCTION gm_death2014.v5_domain_event_bridge_2014() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_death2014.v5_domain_event_bridge_2014()
  FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS domain_event_v5_death_bridge_2014 ON gm_combat.domain_events;
CREATE TRIGGER domain_event_v5_death_bridge_2014
AFTER INSERT ON gm_combat.domain_events
FOR EACH ROW EXECUTE FUNCTION gm_death2014.v5_domain_event_bridge_2014();

NOTIFY pgrst,'reload schema';
COMMIT;
