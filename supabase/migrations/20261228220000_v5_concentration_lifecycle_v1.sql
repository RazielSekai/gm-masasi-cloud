-- V5 authoritative concentration sessions and damage-triggered Constitution saves.
-- Damage uses post-resistance damage before temporary HP absorption for the PHB 2014 DC.
BEGIN;

CREATE TABLE IF NOT EXISTS gm_combat.concentration_sessions (
  concentration_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL,
  encounter_id uuid NOT NULL,
  caster_member_id uuid NOT NULL,
  spell_id text NOT NULL,
  cast_operation_id uuid NOT NULL,
  status text NOT NULL DEFAULT 'active'
    CHECK (status IN ('active','replaced','broken','ended','expired')),
  started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  started_round integer,
  started_turn_id uuid,
  duration_snapshot jsonb NOT NULL DEFAULT '[]'::jsonb
    CHECK (jsonb_typeof(duration_snapshot)='array'),
  effect_recipes_snapshot jsonb NOT NULL DEFAULT '[]'::jsonb
    CHECK (jsonb_typeof(effect_recipes_snapshot)='array'),
  ended_at timestamptz,
  end_reason text,
  UNIQUE (concentration_id,room_id,caster_member_id)
);
ALTER TABLE gm_combat.concentration_sessions OWNER TO postgres;
CREATE UNIQUE INDEX IF NOT EXISTS concentration_sessions_one_active_per_caster
  ON gm_combat.concentration_sessions(room_id,caster_member_id)
  WHERE status='active';
CREATE INDEX IF NOT EXISTS concentration_sessions_encounter_status
  ON gm_combat.concentration_sessions(room_id,encounter_id,status);

CREATE TABLE IF NOT EXISTS gm_combat.pending_concentration_saves (
  save_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL,
  encounter_id uuid NOT NULL,
  caster_member_id uuid NOT NULL,
  concentration_id uuid NOT NULL,
  spell_id text NOT NULL,
  source_event_id uuid NOT NULL,
  damage_amount integer NOT NULL CHECK (damage_amount > 0),
  save_dc integer NOT NULL CHECK (save_dc >= 10),
  caster_snapshot jsonb NOT NULL CHECK (jsonb_typeof(caster_snapshot)='object'),
  source_revision bigint,
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','resolved','superseded','cancelled')),
  receipt_id uuid,
  result jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  resolved_at timestamptz,
  UNIQUE (source_event_id,caster_member_id)
);
ALTER TABLE gm_combat.pending_concentration_saves OWNER TO postgres;
CREATE INDEX IF NOT EXISTS pending_concentration_saves_player_status
  ON gm_combat.pending_concentration_saves(room_id,caster_member_id,status,created_at);

ALTER TABLE gm_combat.concentration_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE gm_combat.pending_concentration_saves ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.concentration_sessions FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON TABLE gm_combat.pending_concentration_saves FROM PUBLIC,anon,authenticated,service_role;

-- Clear only the concentration marker while preserving/re-attesting the rest of the
-- current character JSON. The S-02 invalidation trigger bumps the revision, after
-- which this trusted owner function restores the exact updated approved snapshot.
CREATE OR REPLACE FUNCTION gm_combat.end_character_concentration_v1(
  p_room_id uuid,p_encounter_id uuid,p_member_id uuid,p_expected_spell_id text,p_reason text
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_player public.dnd_players%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_spellcasting jsonb;
  v_character jsonb;
  v_skill_ranks jsonb;
  v_revision bigint;
BEGIN
  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=p_member_id AND room_id=p_room_id AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RETURN false; END IF;
  v_spellcasting:=coalesce(v_player.character->'spellcasting','{}'::jsonb);
  IF coalesce(v_spellcasting->>'concentration','')=''
     OR v_spellcasting->>'concentration' IS DISTINCT FROM p_expected_spell_id THEN
    RETURN false;
  END IF;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_member_id FOR UPDATE;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text
   FOR UPDATE;

  v_skill_ranks:=coalesce(v_binding.approved_sheet->'s02SkillRanks',
    v_state.sheet_snapshot->'s02SkillRanks','{}'::jsonb);
  v_spellcasting:=v_spellcasting||jsonb_build_object(
    'concentration','','concentrationStartedAt','',
    'concentrationDurationMultiplier',1,
    'updatedAt',clock_timestamp()::text
  );
  v_character:=jsonb_set(v_player.character,'{spellcasting}',v_spellcasting,true);

  -- Close the relational session before updating the character marker; the
  -- generic character-sync trigger must not overwrite "broken" with "ended".
  UPDATE gm_combat.concentration_sessions
     SET status=CASE WHEN p_reason='concentration_save_failed' THEN 'broken' ELSE 'ended' END,
         ended_at=clock_timestamp(),end_reason=p_reason
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND caster_member_id=p_member_id AND spell_id=p_expected_spell_id AND status='active';
  UPDATE gm_combat.pending_concentration_saves
     SET status='superseded',resolved_at=clock_timestamp()
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND caster_member_id=p_member_id AND spell_id=p_expected_spell_id AND status='pending';

  PERFORM set_config('gm_combat.hp_write_authorized','on',true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=p_member_id AND room_id=p_room_id
   RETURNING character INTO v_character;

  IF FOUND AND v_binding.member_id IS NOT NULL THEN
    UPDATE gm_s02.bindings
       SET approved_sheet=v_character||jsonb_build_object('s02SkillRanks',v_skill_ranks),
           approved_revision=revision
     WHERE room_id=p_room_id AND member_id=p_member_id
     RETURNING revision INTO v_revision;

    UPDATE gm_combat.combatant_states
       SET source_revision=v_revision,
           sheet_snapshot=(SELECT approved_sheet FROM gm_s02.bindings
                             WHERE room_id=p_room_id AND member_id=p_member_id),
           resource_snapshot=jsonb_set(coalesce(resource_snapshot,'{}'::jsonb),
             '{spellcasting}',v_spellcasting,true),
           state_revision=state_revision+1,
           updated_at=clock_timestamp()
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text;
  END IF;

  RETURN true;
END;
$fn$;
ALTER FUNCTION gm_combat.end_character_concentration_v1(uuid,uuid,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.end_character_concentration_v1(uuid,uuid,uuid,text,text)
  FROM PUBLIC,anon,authenticated,service_role;

-- Keep the relational session projection synchronized with manual/owner character
-- changes. A normal HP/temp-HP/condition snapshot update does not touch concentration.
CREATE OR REPLACE FUNCTION gm_combat.sync_concentration_session_from_character_v1()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat
AS $fn$
DECLARE
  v_old text;
  v_new text;
BEGIN
  v_old:=nullif(OLD.character->'spellcasting'->>'concentration','');
  v_new:=nullif(NEW.character->'spellcasting'->>'concentration','');
  IF v_old IS DISTINCT FROM v_new AND v_old IS NOT NULL THEN
    UPDATE gm_combat.concentration_sessions
       SET status=CASE WHEN v_new IS NULL THEN 'ended' ELSE 'replaced' END,
           ended_at=clock_timestamp(),
           end_reason=CASE WHEN v_new IS NULL THEN 'concentration_removed' ELSE 'concentration_replaced' END
     WHERE room_id=NEW.room_id AND caster_member_id=NEW.id
       AND spell_id=v_old AND status='active';
    UPDATE gm_combat.pending_concentration_saves
       SET status='superseded',resolved_at=clock_timestamp()
     WHERE room_id=NEW.room_id AND caster_member_id=NEW.id
       AND spell_id=v_old AND status='pending';
  END IF;
  RETURN NEW;
END;
$fn$;
ALTER FUNCTION gm_combat.sync_concentration_session_from_character_v1() OWNER TO postgres;
DROP TRIGGER IF EXISTS dnd_player_concentration_session_sync_v1 ON public.dnd_players;
CREATE TRIGGER dnd_player_concentration_session_sync_v1
  AFTER UPDATE OF character ON public.dnd_players
  FOR EACH ROW EXECUTE FUNCTION gm_combat.sync_concentration_session_from_character_v1();

-- Domain-event projector: starts/replaces concentration sessions after an accepted
-- spell cast and creates one independent pending save for each real damage event.
CREATE OR REPLACE FUNCTION gm_combat.project_concentration_lifecycle_event_v1()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_spell gm_combat.spell_catalog_v1%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_caster uuid;
  v_spell_id text;
  v_damage integer;
  v_dc integer;
  v_concentration_id uuid;
  v_snapshot jsonb;
  v_round integer;
  v_turn_id uuid;
  v_incapacitated boolean;
  v_started_at timestamptz;
  v_durations jsonb;
BEGIN
  IF NEW.event_type='combat.spell.cast' THEN
    v_caster:=nullif(NEW.payload->>'caster_member_id','')::uuid;
    v_spell_id:=NEW.payload->>'spell_id';
    IF v_caster IS NULL OR v_spell_id IS NULL THEN
      RETURN NEW;
    END IF;
    SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
     WHERE spell_id=v_spell_id AND status='verified' AND ruleset='dnd5e-2014';
    IF NOT FOUND OR NOT v_spell.concentration THEN RETURN NEW; END IF;

    UPDATE gm_combat.concentration_sessions
       SET status='replaced',ended_at=clock_timestamp(),end_reason='concentration_replaced'
     WHERE room_id=NEW.room_id AND caster_member_id=v_caster AND status='active';
    UPDATE gm_combat.pending_concentration_saves
       SET status='superseded',resolved_at=clock_timestamp()
     WHERE room_id=NEW.room_id AND caster_member_id=v_caster AND status='pending';

    SELECT coalesce((initiative_state->>'round')::integer,1),
           nullif(initiative_state->>'turn_id','')::uuid
      INTO v_round,v_turn_id
      FROM gm_combat.encounters
     WHERE room_id=NEW.room_id AND encounter_id=NEW.aggregate_id;
    SELECT nullif(character->'spellcasting'->>'concentrationStartedAt','')::timestamptz
      INTO v_started_at FROM public.dnd_players
     WHERE room_id=NEW.room_id AND id=v_caster;
    SELECT coalesce(jsonb_agg(jsonb_build_object(
             'effect_id',value->>'effect_id','duration',value->'duration')),
             '[]'::jsonb)
      INTO v_durations
      FROM jsonb_array_elements(v_spell.effect_recipes) recipe(value)
     WHERE value ? 'duration' AND value->'duration'<>'null'::jsonb;

    INSERT INTO gm_combat.concentration_sessions(
      room_id,encounter_id,caster_member_id,spell_id,cast_operation_id,status,
      started_at,started_round,started_turn_id,duration_snapshot,effect_recipes_snapshot
    ) VALUES (
      NEW.room_id,NEW.aggregate_id,v_caster,v_spell_id,NEW.operation_id,'active',
      coalesce(v_started_at,clock_timestamp()),v_round,v_turn_id,v_durations,v_spell.effect_recipes
    );
    RETURN NEW;
  END IF;

  IF NEW.event_type NOT IN ('combat.damage.applied','combat.condition_add.applied','combat.condition_added') THEN
    RETURN NEW;
  END IF;
  IF coalesce(NEW.payload->'effect'->>'target_actor_id','') !~
       '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    RETURN NEW;
  END IF;
  v_caster:=(NEW.payload->'effect'->>'target_actor_id')::uuid;

  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=NEW.room_id AND encounter_id=NEW.aggregate_id AND actor_id=v_caster::text;
  IF NOT FOUND OR v_state.actor_type<>'player' THEN RETURN NEW; END IF;
  SELECT * INTO v_player FROM public.dnd_players
   WHERE room_id=NEW.room_id AND id=v_caster AND role='player';
  IF NOT FOUND THEN RETURN NEW; END IF;
  v_spell_id:=nullif(v_player.character->'spellcasting'->>'concentration','');
  IF v_spell_id IS NULL THEN RETURN NEW; END IF;

  v_incapacitated:=coalesce(v_state.hit_points,1)<=0
    OR EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_state.conditions,'[]'::jsonb)) condition(value)
       WHERE lower(coalesce(condition.value->>'condition_id',
         condition.value->>'conditionId',condition.value #>> '{}'))
         IN ('incapacitated','unconscious','stunned','paralyzed','petrified','bilincsiz','sersemlemis','felcli','taslasmis','baygın','felçli','taşlaşmış')
    );
  IF v_incapacitated THEN
    PERFORM gm_combat.end_character_concentration_v1(
      NEW.room_id,NEW.aggregate_id,v_caster,v_spell_id,
      CASE WHEN v_state.hit_points<=0 THEN 'caster_dropped_to_zero_hp' ELSE 'caster_incapacitated' END
    );
    RETURN NEW;
  END IF;

  IF NEW.event_type NOT IN ('combat.damage.applied') THEN RETURN NEW; END IF;
  IF coalesce(NEW.payload->'effect'->>'final_damage','') !~ '^[1-9][0-9]{0,8}$' THEN
    RETURN NEW;
  END IF;
  v_damage:=(NEW.payload->'effect'->>'final_damage')::integer;
  v_dc:=greatest(10,floor(v_damage::numeric/2)::integer);

  SELECT concentration_id INTO v_concentration_id
    FROM gm_combat.concentration_sessions
   WHERE room_id=NEW.room_id AND encounter_id=NEW.aggregate_id
     AND caster_member_id=v_caster AND spell_id=v_spell_id AND status='active'
   ORDER BY started_at DESC LIMIT 1;
  IF v_concentration_id IS NULL THEN
    SELECT * INTO v_spell FROM gm_combat.spell_catalog_v1
     WHERE spell_id=v_spell_id AND status='verified' AND ruleset='dnd5e-2014' AND concentration=true;
    IF NOT FOUND THEN RETURN NEW; END IF;
    INSERT INTO gm_combat.concentration_sessions(
      room_id,encounter_id,caster_member_id,spell_id,cast_operation_id,status,
      started_at,started_round,started_turn_id,duration_snapshot,effect_recipes_snapshot
    ) VALUES (
      NEW.room_id,NEW.aggregate_id,v_caster,v_spell_id,NEW.operation_id,'active',
      clock_timestamp(),coalesce((SELECT (initiative_state->>'round')::integer
        FROM gm_combat.encounters WHERE encounter_id=NEW.aggregate_id),1),
      (SELECT nullif(initiative_state->>'turn_id','')::uuid
        FROM gm_combat.encounters WHERE encounter_id=NEW.aggregate_id),
      '[]'::jsonb,v_spell.effect_recipes
    ) RETURNING concentration_id INTO v_concentration_id;
  END IF;

  v_snapshot:=coalesce(v_state.sheet_snapshot,'{}'::jsonb);
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=NEW.room_id AND member_id=v_caster;
  IF jsonb_typeof(v_snapshot) IS DISTINCT FROM 'object' OR v_snapshot='{}'::jsonb THEN
    v_snapshot:=coalesce(v_binding.approved_sheet,'{}'::jsonb);
  END IF;
  IF jsonb_typeof(v_snapshot) IS DISTINCT FROM 'object' OR v_snapshot='{}'::jsonb THEN
    RETURN NEW;
  END IF;
  INSERT INTO gm_combat.pending_concentration_saves(
    room_id,encounter_id,caster_member_id,concentration_id,spell_id,
    source_event_id,damage_amount,save_dc,caster_snapshot,source_revision
  ) VALUES (
    NEW.room_id,NEW.aggregate_id,v_caster,v_concentration_id,v_spell_id,
    NEW.event_id,v_damage,v_dc,v_snapshot,v_state.source_revision
  ) ON CONFLICT(source_event_id,caster_member_id) DO NOTHING;

  RETURN NEW;
END;
$fn$;
ALTER FUNCTION gm_combat.project_concentration_lifecycle_event_v1() OWNER TO postgres;
DROP TRIGGER IF EXISTS domain_event_concentration_lifecycle_v1 ON gm_combat.domain_events;
CREATE TRIGGER domain_event_concentration_lifecycle_v1
  AFTER INSERT ON gm_combat.domain_events
  FOR EACH ROW EXECUTE FUNCTION gm_combat.project_concentration_lifecycle_event_v1();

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
    'save_dc',save_dc,'created_at',created_at
  ) ORDER BY created_at),'[]'::jsonb)
    INTO v_pending
    FROM gm_combat.pending_concentration_saves
   WHERE room_id=v_room.id AND caster_member_id=v_member AND status='pending';
  RETURN jsonb_build_object('status','ok','pending',v_pending);
END;
$fn$;

CREATE OR REPLACE FUNCTION public.s02_roll_concentration_save_v1(
  p_code text,p_invite text,p_save_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_pending gm_combat.pending_concentration_saves%ROWTYPE;
  v_member uuid;
  v_sheet jsonb;
  v_feats jsonb;
  v_choice jsonb;
  v_spellcasting jsonb;
  v_character jsonb;
  v_class text;
  v_level integer;
  v_con integer;
  v_modifier integer;
  v_proficiency integer;
  v_proficient boolean;
  v_war_caster boolean:=false;
  v_die_a integer;
  v_die_b integer;
  v_natural integer;
  v_total integer;
  v_mode text:='normal';
  v_success boolean;
  v_result jsonb;
  v_receipt_id uuid:=gen_random_uuid();
  v_permit_id uuid:=gen_random_uuid();
  v_action_id uuid:=gen_random_uuid();
  v_event_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
  v_skill_ranks jsonb;
  v_revision bigint;
  v_roll_message text;
BEGIN
  IF p_save_id IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_CONCENTRATION_SAVE_ID_REQUIRED');
  END IF;
  SELECT * INTO v_room FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_ROOM_OR_INVITE_INVALID');
  END IF;
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_pending FROM gm_combat.pending_concentration_saves
   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member
   FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','S02_CONCENTRATION_SAVE_NOT_FOUND');
  END IF;
  IF v_pending.status='resolved' THEN
    RETURN coalesce(v_pending.result,jsonb_build_object('status','duplicate','save_id',p_save_id))
      || jsonb_build_object('status','duplicate','idempotent',true,'receipt_id',v_pending.receipt_id);
  END IF;
  IF v_pending.status<>'pending' THEN
    RETURN jsonb_build_object('status','stale','error_code','S02_CONCENTRATION_SAVE_NO_LONGER_PENDING',
      'save_id',p_save_id,'pending_status',v_pending.status);
  END IF;

  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF NOT FOUND OR coalesce(v_player.character->'spellcasting'->>'concentration','')
       IS DISTINCT FROM v_pending.spell_id THEN
    UPDATE gm_combat.pending_concentration_saves
       SET status='superseded',resolved_at=clock_timestamp()
     WHERE save_id=p_save_id;
    RETURN jsonb_build_object('status','stale','error_code','S02_CONCENTRATION_CHANGED',
      'save_id',p_save_id);
  END IF;

  v_sheet:=v_pending.caster_snapshot;
  IF jsonb_typeof(v_sheet->'abilityScores') IS DISTINCT FROM 'object'
     OR coalesce(v_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_CONCENTRATION_APPROVED_SNAPSHOT_INVALID');
  END IF;
  v_level:=(v_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20
     OR coalesce(v_sheet->'abilityScores'->>'con','') !~ '^[0-9]{1,2}$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_CONCENTRATION_CONSTITUTION_INVALID');
  END IF;
  v_con:=(v_sheet->'abilityScores'->>'con')::integer;
  IF v_con NOT BETWEEN 3 AND 30 THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_CONCENTRATION_CONSTITUTION_INVALID');
  END IF;
  v_class:=coalesce(v_sheet->>'class','');
  v_modifier:=floor((v_con-10)::numeric/2)::integer;
  v_proficiency:=2+floor((v_level-1)::numeric/4)::integer;
  v_proficient:=CASE v_class
    WHEN 'Barbarian' THEN true
    WHEN 'Fighter' THEN true
    WHEN 'Sorcerer' THEN true
    ELSE false END;

  v_feats:=CASE WHEN jsonb_typeof(v_sheet->'featChoices')='array'
    THEN v_sheet->'featChoices' ELSE '[]'::jsonb END;
  v_feats:=v_feats||CASE WHEN jsonb_typeof(v_sheet->'asiChoices')='array'
    THEN (SELECT coalesce(jsonb_agg(value),'[]'::jsonb) FROM jsonb_array_elements(v_sheet->'asiChoices')
           WHERE value->>'type'='feat') ELSE '[]'::jsonb END;
  FOR v_choice IN SELECT value FROM jsonb_array_elements(v_feats)
  LOOP
    IF lower(coalesce(v_choice->>'featId',v_choice->>'feat_id',''))='feat_phb_2014_resilient'
       OR lower(coalesce(v_choice->>'featName',v_choice->>'name','')) LIKE '%resilient%'
       OR lower(coalesce(v_choice->>'featName',v_choice->>'name','')) LIKE '%dirençli%' THEN
      IF lower(coalesce(v_choice->>'featAbility',v_choice->>'ability','')) IN ('con','constitution','dayaniklilik','dayanıklılık') THEN
        v_proficient:=true;
      END IF;
    END IF;
    IF lower(coalesce(v_choice->>'featId',v_choice->>'feat_id',''))='feat_phb_2014_war_caster'
       OR lower(coalesce(v_choice->>'featName',v_choice->>'name','')) LIKE '%war caster%'
       OR lower(coalesce(v_choice->>'featName',v_choice->>'name','')) LIKE '%savaş büyücüsü%' THEN
      v_war_caster:=true;
    END IF;
  END LOOP;
  IF v_war_caster THEN
    v_mode:='advantage';
    v_die_a:=1+floor(random()*20)::integer;
    v_die_b:=1+floor(random()*20)::integer;
    v_natural:=greatest(v_die_a,v_die_b);
  ELSE
    v_die_a:=1+floor(random()*20)::integer;
    v_die_b:=NULL;
    v_natural:=v_die_a;
  END IF;
  v_total:=v_natural+v_modifier+CASE WHEN v_proficient THEN v_proficiency ELSE 0 END;
  -- Natural 1/20 do not automatically fail/succeed on a 2014 saving throw.
  v_success:=v_total>=v_pending.save_dc;

  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','rejected','error_code','S02_CONCENTRATION_BINDING_NOT_FOUND');
  END IF;

  IF NOT v_success THEN
    PERFORM gm_combat.end_character_concentration_v1(
      v_room.id,v_pending.encounter_id,v_member,v_pending.spell_id,'concentration_save_failed'
    );
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;

  v_result:=jsonb_build_object(
    'status','resolved','save_id',p_save_id,'spell_id',v_pending.spell_id,
    'damage_amount',v_pending.damage_amount,'dc',v_pending.save_dc,
    'roll_kind','concentration_save','ability','con','dice',
      CASE WHEN v_die_b IS NULL THEN jsonb_build_array(v_die_a) ELSE jsonb_build_array(v_die_a,v_die_b) END,
    'natural',v_natural,'constitution_modifier',v_modifier,
    'proficiency_bonus',v_proficiency,'proficient',v_proficient,
    'war_caster_advantage',v_war_caster,'total',v_total,'success',v_success,
    'concentration_now',CASE WHEN v_success THEN v_pending.spell_id ELSE '' END,
    'roll_authority','s02_server'
  );
  v_result:=v_result||jsonb_build_object('receipt_id',v_receipt_id);

  v_roll_message:=format('Odaklanma kurtarma atışı · %s hasar · ZN %s · D20 [%s] · Dayanıklılık %s · Toplam %s · %s',
    v_pending.damage_amount,v_pending.save_dc,
    array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_result->'dice')),', '),
    CASE WHEN v_proficient THEN '+' ELSE '' END||
      (v_modifier+CASE WHEN v_proficient THEN v_proficiency ELSE 0 END),
    v_total,CASE WHEN v_success THEN 'ODAKLANMA SÜRÜYOR' ELSE 'ODAKLANMA KIRILDI' END
  );
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,'con',NULL,v_mode,
    clock_timestamp()+interval '5 minutes',
    encode(sha256(convert_to(p_save_id::text||'|'||v_pending.source_event_id::text||'|'||
      v_pending.spell_id||'|'||v_pending.save_dc::text||'|'||v_total::text,'UTF8')),'hex'),
    coalesce(v_binding.revision,v_pending.source_revision)
  );
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES (
    v_receipt_id,v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,
    v_result,clock_timestamp()+interval '1 year',clock_timestamp()
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_roll_message,'party');

  UPDATE gm_combat.pending_concentration_saves
     SET status='resolved',receipt_id=v_receipt_id,result=v_result,resolved_at=clock_timestamp()
   WHERE save_id=p_save_id;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_pending.encounter_id FOR UPDATE;
  IF FOUND THEN
    UPDATE gm_combat.encounters SET revision=revision+1,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND encounter_id=v_pending.encounter_id;
    INSERT INTO gm_combat.domain_events(
      event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
      aggregate_revision,sequence_no,event_type,payload,visibility
    ) VALUES (
      v_event_id,v_operation_id,v_command_id,v_pending.encounter_id,v_encounter.world_id,
      v_encounter.campaign_id,v_room.id,v_encounter.revision+1,1,
      'combat.spell.concentration_save_resolved',
      jsonb_build_object('save_id',p_save_id,'concentration_id',v_pending.concentration_id,
        'caster_member_id',v_member,'spell_id',v_pending.spell_id,
        'source_event_id',v_pending.source_event_id,'result',v_result),
      'room'
    );
    INSERT INTO gm_combat.transactional_outbox(
      event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
    ) VALUES (
      v_event_id,v_pending.encounter_id,v_encounter.world_id,v_encounter.campaign_id,
      v_room.id,v_encounter.revision+1,'combat.spell.concentration_save_resolved',
      jsonb_build_object('event_id',v_event_id,'encounter_id',v_pending.encounter_id,
        'event_type','combat.spell.concentration_save_resolved','result',v_result),
      'pending'
    );
  END IF;
  RETURN v_result||jsonb_build_object('receipt_id',v_receipt_id);
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_concentration_saves_v1(text,text) OWNER TO postgres;
ALTER FUNCTION public.s02_roll_concentration_save_v1(text,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_concentration_saves_v1(text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.s02_roll_concentration_save_v1(text,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_concentration_saves_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_concentration_save_v1(text,text,uuid) TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
