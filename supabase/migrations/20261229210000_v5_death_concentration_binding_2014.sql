BEGIN;

-- Canonical 2014 Constitution-save proficiency, preferring the approved progression projection.
CREATE OR REPLACE FUNCTION gm_combat.has_constitution_save_proficiency_2014(p_sheet jsonb)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path TO 'pg_catalog'
AS $$
DECLARE
  v_proficiencies jsonb;
  v_class text;
BEGIN
  v_proficiencies := coalesce(
    p_sheet #> '{classProgressionV1,sheet,savingThrowProficiencies}',
    p_sheet #> '{classProgressionV1,savingThrowProficiencies}',
    p_sheet->'savingThrowProficiencies'
  );

  IF jsonb_typeof(v_proficiencies)='array' AND EXISTS (
      SELECT 1
      FROM jsonb_array_elements_text(v_proficiencies) AS proficiency(value)
      WHERE translate(lower(proficiency.value),'çğıöşü','cgiosu')
        IN ('constitution','con','dayaniklilik')
    ) THEN
    RETURN true;
  END IF;

  v_class := regexp_replace(
    translate(lower(coalesce(p_sheet->>'class',p_sheet->>'className','')),
      'çğıöşü','cgiosu'),
    '[^a-z0-9]','','g'
  );
  RETURN v_class IN ('barbarian','barbar','fighter','savasci','sorcerer','buyucuasli');
END;
$$;

CREATE OR REPLACE FUNCTION gm_combat.constitution_save_bonus_2014(p_sheet jsonb)
RETURNS integer
LANGUAGE plpgsql
IMMUTABLE
SET search_path TO 'pg_catalog'
AS $$
DECLARE
  v_bonuses jsonb;
  v_value jsonb;
  v_text text;
BEGIN
  v_bonuses := coalesce(
    p_sheet->'savingThrowBonuses',
    p_sheet #> '{classProgressionV1,sheet,savingThrowBonuses}'
  );
  IF jsonb_typeof(v_bonuses)='object' THEN
    v_value := coalesce(v_bonuses->'constitution',v_bonuses->'con',
      v_bonuses->'dayaniklilik',v_bonuses->'dayanıklılık');
  ELSIF jsonb_typeof(v_bonuses)='array' THEN
    SELECT item.value INTO v_value
    FROM jsonb_array_elements(v_bonuses) AS item(value)
    WHERE translate(lower(coalesce(item.value->>'ability',item.value->>'abilityId',
      item.value->>'save','')),'çğıöşü','cgiosu')
      IN ('constitution','con','dayaniklilik')
    LIMIT 1;
  END IF;

  IF v_value IS NULL THEN RETURN 0; END IF;
  IF jsonb_typeof(v_value)='object' THEN
    v_text := coalesce(v_value->>'bonus',v_value->>'value',v_value->>'amount',
      v_value->>'modifier');
  ELSE
    v_text := v_value #>> '{}';
  END IF;
  IF coalesce(v_text,'') !~ '^-?[0-9]{1,3}$' THEN RETURN 0; END IF;
  RETURN least(50,greatest(-50,v_text::integer));
END;
$$;

REVOKE ALL ON FUNCTION gm_combat.has_constitution_save_proficiency_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_combat.constitution_save_bonus_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

-- Patch the existing server-authoritative concentration roller without changing its receipt contract.
DO $$
DECLARE
  v_def text;
  v_old text;
BEGIN
  v_def := pg_get_functiondef(
    'public.s02_roll_concentration_save_v1(text,text,uuid)'::regprocedure
  );

  v_old := '  v_proficiency integer;';
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'CONCENTRATION_PATCH_DECLARATION_ANCHOR_MISSING'; END IF;
  v_def := replace(v_def,v_old,v_old||E'\n  v_save_bonus integer:=0;');

  v_old := $anchor$v_proficient:=CASE v_class
    WHEN 'Barbarian' THEN true
    WHEN 'Fighter' THEN true
    WHEN 'Sorcerer' THEN true
    ELSE false END;$anchor$;
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'CONCENTRATION_PATCH_CLASS_ANCHOR_MISSING'; END IF;
  v_def := replace(v_def,$anchor$v_proficient:=CASE v_class
    WHEN 'Barbarian' THEN true
    WHEN 'Fighter' THEN true
    WHEN 'Sorcerer' THEN true
    ELSE false END;$anchor$,
    'v_proficient:=gm_combat.has_constitution_save_proficiency_2014(v_sheet);'
    ||E'\n  v_save_bonus:=gm_combat.constitution_save_bonus_2014(v_sheet);');

  v_old := 'v_total:=v_natural+v_modifier+CASE WHEN v_proficient THEN v_proficiency ELSE 0 END;';
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'CONCENTRATION_PATCH_TOTAL_ANCHOR_MISSING'; END IF;
  v_def := replace(v_def,v_old,
    'v_total:=v_natural+v_modifier+CASE WHEN v_proficient THEN v_proficiency ELSE 0 END+v_save_bonus;');

  v_old := '''constitution_modifier'',v_modifier,';
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'CONCENTRATION_PATCH_RESULT_ANCHOR_MISSING'; END IF;
  v_def := replace(v_def,v_old,v_old||E'\n    ''saving_throw_bonus'',v_save_bonus,');

  v_old := $anchor$CASE WHEN v_proficient THEN '+' ELSE '' END||
      (v_modifier+CASE WHEN v_proficient THEN v_proficiency ELSE 0 END),$anchor$;
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'CONCENTRATION_PATCH_MESSAGE_ANCHOR_MISSING'; END IF;
  v_def := replace(v_def,$anchor$CASE WHEN v_proficient THEN '+' ELSE '' END||
      (v_modifier+CASE WHEN v_proficient THEN v_proficiency ELSE 0 END),$anchor$,
    $replacement$CASE WHEN (v_modifier+CASE WHEN v_proficient THEN v_proficiency ELSE 0 END+v_save_bonus)>=0 THEN '+' ELSE '' END||
      (v_modifier+CASE WHEN v_proficient THEN v_proficiency ELSE 0 END+v_save_bonus),$replacement$);

  EXECUTE v_def;
END;
$$;

-- Align S-02 concentration save locking with V5 (encounter -> player -> binding).
DO $concentration_lock_patch$
DECLARE
  v_def text;
  v_old text;
  v_new text;
BEGIN
  v_def:=pg_get_functiondef(
    'public.s02_roll_concentration_save_v1(text,text,uuid)'::regprocedure
  );
  v_old:=$anchor$  IF v_pending.status<>'pending' THEN
    RETURN jsonb_build_object('status','stale','error_code','S02_CONCENTRATION_SAVE_NO_LONGER_PENDING',
      'save_id',p_save_id,'pending_status',v_pending.status);
  END IF;

  SELECT * INTO v_player FROM public.dnd_players$anchor$;
  IF position(v_old in v_def)=0 THEN
    RAISE EXCEPTION 'CONCENTRATION_LOCK_ORDER_ANCHOR_MISSING';
  END IF;
  v_new:=$replacement$  IF v_pending.status<>'pending' THEN
    RETURN jsonb_build_object('status','stale','error_code','S02_CONCENTRATION_SAVE_NO_LONGER_PENDING',
      'save_id',p_save_id,'pending_status',v_pending.status);
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_pending.encounter_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    UPDATE gm_combat.pending_concentration_saves
       SET status='superseded',resolved_at=clock_timestamp()
     WHERE save_id=p_save_id AND status='pending';
    RETURN jsonb_build_object('status','stale','error_code','S02_CONCENTRATION_ENCOUNTER_NOT_ACTIVE',
      'save_id',p_save_id);
  END IF;

  SELECT * INTO v_player FROM public.dnd_players$replacement$;
  v_def:=replace(v_def,v_old,v_new);
  EXECUTE v_def;
END;
$concentration_lock_patch$;

-- Re-read and lock the pending save only after the encounter lock is held.
DO $concentration_pending_lock_patch$
DECLARE
  v_def text;
  v_old text;
BEGIN
  v_def:=pg_get_functiondef(
    'public.s02_roll_concentration_save_v1(text,text,uuid)'::regprocedure
  );
  v_old:=$anchor$   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member
   FOR UPDATE;$anchor$;
  IF position(v_old in v_def)=0 THEN
    RAISE EXCEPTION 'CONCENTRATION_PENDING_INITIAL_READ_ANCHOR_MISSING';
  END IF;
  v_def:=replace(v_def,v_old,$replacement$   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member;$replacement$);
  v_old:=$anchor$  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;$anchor$;
  IF position(v_old in v_def)=0 THEN
    RAISE EXCEPTION 'CONCENTRATION_PENDING_LOCK_INSERT_ANCHOR_MISSING';
  END IF;
  v_def:=replace(v_def,v_old,$replacement$  SELECT * INTO v_pending FROM gm_combat.pending_concentration_saves
   WHERE save_id=p_save_id AND room_id=v_room.id AND caster_member_id=v_member
   FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','S02_CONCENTRATION_SAVE_NOT_FOUND');
  END IF;
  IF v_pending.status='resolved' THEN
    RETURN coalesce(v_pending.result,jsonb_build_object('status','duplicate','save_id',p_save_id))
      ||jsonb_build_object('status','duplicate','idempotent',true,'receipt_id',v_pending.receipt_id);
  END IF;
  IF v_pending.status<>'pending' THEN
    RETURN jsonb_build_object('status','stale','error_code','S02_CONCENTRATION_SAVE_NO_LONGER_PENDING',
      'save_id',p_save_id,'pending_status',v_pending.status);
  END IF;

  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;$replacement$);
  EXECUTE v_def;
END;
$concentration_pending_lock_patch$;

-- V5 is the trusted HP writer. Let its transaction pass the older death guard;
-- ordinary client writes remain rejected.
DO $$
DECLARE
  v_def text;
  v_old text := 'and coalesce(current_setting(''gm_death2014.applying'',true),'''')<>''on''';
  v_new text := v_old || E'\n    and coalesce(current_setting(''gm_combat.hp_write_authorized'',true),'''')<>''on''';
BEGIN
  v_def := pg_get_functiondef('gm_death2014.guard_hp()'::regprocedure);
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'DEATH_GUARD_PATCH_ANCHOR_MISSING'; END IF;
  v_def := replace(v_def,v_old,v_new);
  EXECUTE v_def;
END;
$$;

-- Carry the server-calculated critical flag all the way from the S-02 attack receipt
-- into the V5 damage event, so a hit against a dying creature can add two failures.
DO $$
DECLARE
  v_def text;
  v_old text;
BEGIN
  v_def := pg_get_functiondef(
    'public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
  );

  v_old := 'NOT BETWEEN 3 AND 6';
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'V5_EFFECT_KEY_LIMIT_ANCHOR_MISSING'; END IF;
  v_def := replace(v_def,v_old,'NOT BETWEEN 3 AND 7');

  v_old := $anchor$IF v_effect ? 'magical' AND jsonb_typeof(v_effect->'magical') IS DISTINCT FROM 'boolean' THEN
        RAISE EXCEPTION 'V5_COMBAT_DAMAGE_MAGICAL_FLAG_INVALID';
      END IF;$anchor$;
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'V5_EFFECT_CRITICAL_VALIDATION_ANCHOR_MISSING'; END IF;
  v_def := replace(v_def,$anchor$IF v_effect ? 'magical' AND jsonb_typeof(v_effect->'magical') IS DISTINCT FROM 'boolean' THEN
        RAISE EXCEPTION 'V5_COMBAT_DAMAGE_MAGICAL_FLAG_INVALID';
      END IF;$anchor$,
    $replacement$IF v_effect ? 'magical' AND jsonb_typeof(v_effect->'magical') IS DISTINCT FROM 'boolean' THEN
        RAISE EXCEPTION 'V5_COMBAT_DAMAGE_MAGICAL_FLAG_INVALID';
      END IF;
      IF v_effect ? 'critical' AND jsonb_typeof(v_effect->'critical') IS DISTINCT FROM 'boolean' THEN
        RAISE EXCEPTION 'V5_COMBAT_DAMAGE_CRITICAL_FLAG_INVALID';
      END IF;$replacement$);

  v_old := '''final_damage'',v_final,';
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'V5_EFFECT_CRITICAL_EVENT_ANCHOR_MISSING'; END IF;
  v_def := replace(v_def,v_old,
    v_old||E'\n        ''critical'',coalesce((v_effect->>''critical'')::boolean,false),');

  -- Remove only the unconscious marker that this death system itself added when healing revives a PC.
  v_old := $anchor$WHERE c.value IS DISTINCT FROM '"Bilinçsiz"'::jsonb;$anchor$;
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'V5_HEAL_UNCONSCIOUS_ANCHOR_MISSING'; END IF;
  v_def := replace(v_def,$anchor$WHERE c.value IS DISTINCT FROM '"Bilinçsiz"'::jsonb;$anchor$,
    $replacement$WHERE c.value IS DISTINCT FROM '"Bilinçsiz"'::jsonb
             AND NOT (jsonb_typeof(c.value)='object'
               AND c.value->>'applied_by'='gm-death2014'
               AND lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',''))='unconscious');$replacement$);

  EXECUTE v_def;
END;
$$;

DO $$
DECLARE
  v_def text;
  v_old text;
BEGIN
  v_def := pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );
  v_old := $anchor$    'damage_type',v_damage_type,
    'magical',v_magical
  ));$anchor$;
  IF position(v_old in v_def)=0 THEN RAISE EXCEPTION 'V5_ATTACK_CRITICAL_RECEIPT_ANCHOR_MISSING'; END IF;
  v_def := replace(v_def,$anchor$    'damage_type',v_damage_type,
    'magical',v_magical
  ));$anchor$,
    $replacement$    'damage_type',v_damage_type,
    'magical',v_magical,
    'critical',coalesce((v_attack->>'critical')::boolean,false)
  ));$replacement$);
  EXECUTE v_def;
END;
$$;

-- The internal adapter consumes already-applied V5 damage using the event's before
-- snapshot; it never locks the legacy room row (V5 owns encounter -> player lock order).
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

  v_effect:=(p_request-'_v5_before_hp'-'_v5_before_temp_hp')
    ||jsonb_build_object('now',gm_death2014.clock(p_room_id),'delay_hours',gm_death2014.die(4));
  IF v_kind='death_save' THEN
    v_effect:=v_effect||jsonb_build_object('die',gm_death2014.die(20));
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

CREATE OR REPLACE FUNCTION gm_death2014.sync_v5_projection(
  p_room_id uuid,p_encounter_id uuid,p_member_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $$
DECLARE
  v_character jsonb;
  v_binding gm_s02.bindings%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_skill_ranks jsonb;
  v_approved jsonb;
  v_revision bigint;
BEGIN
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=p_member_id AND room_id=p_room_id AND role='player';
  IF NOT FOUND THEN RETURN; END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=p_room_id AND member_id=p_member_id FOR UPDATE;
  IF NOT FOUND THEN RETURN; END IF;
  SELECT * INTO v_state FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_member_id::text FOR UPDATE;
  IF NOT FOUND THEN RETURN; END IF;

  v_skill_ranks:=coalesce(v_binding.approved_sheet->'s02SkillRanks',
    v_state.sheet_snapshot->'s02SkillRanks','{}'::jsonb);
  v_approved:=v_character||jsonb_build_object('s02SkillRanks',v_skill_ranks);
  UPDATE gm_s02.bindings
     SET approved_sheet=v_approved,approved_revision=revision
   WHERE room_id=p_room_id AND member_id=p_member_id
   RETURNING revision INTO v_revision;
  UPDATE gm_combat.combatant_states
     SET hit_points=coalesce((v_character->>'hp')::integer,hit_points),
         temporary_hit_points=coalesce((v_character->>'tempHp')::integer,0),
         conditions=coalesce(v_character->'conditions','[]'::jsonb),
         source_revision=coalesce(v_revision,source_revision),
         sheet_snapshot=v_approved,
         state_revision=state_revision+1,
         updated_at=clock_timestamp()
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_member_id::text;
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
    v_actor_id:=nullif(NEW.payload->>'current_actor_id','')::uuid;
    v_turn_id:=nullif(NEW.payload->>'turn_id','');
    IF v_actor_id IS NULL OR v_turn_id IS NULL THEN RETURN NEW; END IF;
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

REVOKE ALL ON FUNCTION gm_death2014.apply_v5(uuid,uuid,uuid,jsonb,text)
  FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_death2014.sync_v5_projection(uuid,uuid,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_death2014.v5_domain_event_bridge_2014()
  FROM PUBLIC,anon,authenticated,service_role;

DROP TRIGGER IF EXISTS domain_event_v5_death_bridge_2014 ON gm_combat.domain_events;
CREATE TRIGGER domain_event_v5_death_bridge_2014
AFTER INSERT ON gm_combat.domain_events
FOR EACH ROW EXECUTE FUNCTION gm_death2014.v5_domain_event_bridge_2014();

CREATE OR REPLACE FUNCTION public.death2014_v5_current_turn_result(p_code text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $$
DECLARE
  v_room_id uuid:=(gm_s02.room(p_code)).id;
  v_member uuid:=gm_s02.member(v_room_id);
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_state gm_death2014.states%ROWTYPE;
  v_event gm_death2014.events%ROWTYPE;
BEGIN
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room_id AND status='active'
   ORDER BY updated_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','no_active_encounter'); END IF;
  SELECT * INTO v_turn FROM gm_combat.turn_economy
   WHERE room_id=v_room_id AND encounter_id=v_encounter.encounter_id
   ORDER BY updated_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','turn_unavailable'); END IF;
  IF v_turn.actor_id IS DISTINCT FROM v_member::text THEN
    RETURN jsonb_build_object('status','not_current_turn');
  END IF;

  SELECT * INTO v_state FROM gm_death2014.states
   WHERE room_id=v_room_id AND member_id=v_member;
  IF NOT FOUND OR v_state.status<>'dying' THEN
    RETURN jsonb_build_object('status','not_dying','turn_id',v_turn.turn_id);
  END IF;

  SELECT * INTO v_event FROM gm_death2014.events
   WHERE room_id=v_room_id AND member_id=v_member
     AND kind='death_save' AND turn_id=v_turn.turn_id::text;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','waiting','turn_id',v_turn.turn_id);
  END IF;
  RETURN jsonb_build_object('status','resolved','turn_id',v_turn.turn_id,
    'result',v_event.result);
END;
$$;

REVOKE ALL ON FUNCTION public.death2014_v5_current_turn_result(text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.death2014_v5_current_turn_result(text) TO authenticated;

-- Keep the existing S-02 RPC available to authenticated players only.
GRANT EXECUTE ON FUNCTION public.s02_get_pending_concentration_saves_v1(text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.s02_roll_concentration_save_v1(text,text,uuid) TO authenticated;

-- Migration-time regression checks: canonical/Turkish class names, projected proficiencies,
-- generic saving-throw bonuses, and critical hits against a dying 0-HP character.
DO $$
DECLARE
  v_state jsonb;
  v_result jsonb;
BEGIN
  IF NOT gm_combat.has_constitution_save_proficiency_2014('{"class":"Savaşçı"}'::jsonb)
     OR NOT gm_combat.has_constitution_save_proficiency_2014('{"class":"Barbar"}'::jsonb)
     OR NOT gm_combat.has_constitution_save_proficiency_2014('{"class":"Büyücü Aslı"}'::jsonb)
     OR NOT gm_combat.has_constitution_save_proficiency_2014(
       '{"class":"Wizard","classProgressionV1":{"sheet":{"savingThrowProficiencies":["constitution"]}}}'::jsonb
     )
     OR gm_combat.has_constitution_save_proficiency_2014('{"class":"Büyücü"}'::jsonb)
     OR gm_combat.has_constitution_save_proficiency_2014(
       '{"class":"Barbar","classProgressionV1":{"sheet":{"savingThrowProficiencies":[]}}}'::jsonb
     )=false THEN
    RAISE EXCEPTION 'CONSTITUTION_PROFICIENCY_2014_REGRESSION';
  END IF;
  IF gm_combat.constitution_save_bonus_2014('{"savingThrowBonuses":{"con":2}}'::jsonb)<>2
     OR gm_combat.constitution_save_bonus_2014(
       '{"savingThrowBonuses":[{"ability":"constitution","bonus":3}]}'::jsonb
     )<>3 THEN
    RAISE EXCEPTION 'CONSTITUTION_SAVE_BONUS_2014_REGRESSION';
  END IF;

  v_state:='{"hp":0,"maxHp":12,"tempHp":0,"status":"dying","successes":0,"failures":0,"reviveAt":null}'::jsonb;
  v_result:=gm_death2014.reduce(v_state,
    '{"kind":"damage","amount":1,"critical":true,"now":0,"delay_hours":1}'::jsonb);
  IF (v_result->>'failures')::integer<>2 OR v_result->>'status'<>'dying' THEN
    RAISE EXCEPTION 'DEATH_CRITICAL_TWO_FAILURES_2014_REGRESSION';
  END IF;
  v_result:=gm_death2014.reduce(v_state,
    '{"kind":"death_save","die":20,"now":0,"delay_hours":1}'::jsonb);
  IF (v_result->>'hp')::integer<>1 OR v_result->>'status'<>'active' THEN
    RAISE EXCEPTION 'DEATH_SAVE_NATURAL_20_2014_REGRESSION';
  END IF;
END;
$$;

COMMIT;
