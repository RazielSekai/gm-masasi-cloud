-- D&D 5e 2014 Monk Slow Fall.
-- A fall damage effect is held before HP changes until the Monk uses or
-- declines the reaction. The decision applies damage only through Combat Owner.
BEGIN;

CREATE TABLE gm_combat.slow_fall_windows_2014 (
  window_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL,
  encounter_id uuid NOT NULL,
  target_actor_id text NOT NULL,
  source_actor_id text,
  source_idempotency_key text NOT NULL,
  source_effect jsonb NOT NULL,
  fall_distance_ft integer NOT NULL CHECK (fall_distance_ft BETWEEN 10 AND 10000),
  incoming_damage integer NOT NULL CHECK (incoming_damage BETWEEN 0 AND 99999),
  monk_level integer NOT NULL CHECK (monk_level BETWEEN 4 AND 20),
  expected_revision bigint NOT NULL CHECK (expected_revision >= 1),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','used','passed')),
  last_decision text CHECK (last_decision IN ('use','pass')),
  damage_reduction integer CHECK (damage_reduction BETWEEN 0 AND 99999),
  damage_after_reduction integer CHECK (damage_after_reduction BETWEEN 0 AND 99999),
  result jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT slow_fall_encounter_fk
    FOREIGN KEY (encounter_id)
    REFERENCES gm_combat.encounters(encounter_id) ON DELETE CASCADE,
  CONSTRAINT slow_fall_source_key_unique
    UNIQUE(room_id,source_idempotency_key)
);

CREATE UNIQUE INDEX slow_fall_one_open_window_2014
  ON gm_combat.slow_fall_windows_2014(encounter_id)
  WHERE status='pending';
CREATE INDEX slow_fall_target_pending_2014
  ON gm_combat.slow_fall_windows_2014(room_id,target_actor_id,status,created_at DESC);

ALTER TABLE gm_combat.slow_fall_windows_2014 OWNER TO postgres;
ALTER TABLE gm_combat.slow_fall_windows_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.slow_fall_windows_2014 FROM PUBLIC,anon,authenticated,service_role;
COMMENT ON TABLE gm_combat.slow_fall_windows_2014 IS
  'Server-owned D&D 5e 2014 Monk Slow Fall reaction. Fall damage remains unapplied until the Monk uses or declines the reaction.';

-- Intercept only explicitly tagged fall damage. Ordinary bludgeoning damage is
-- never inferred to be a fall. Any resulting HP change still uses Combat Owner.
DO $patch_slow_fall_combat_effects$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  SELECT pg_get_functiondef(
    'public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
  ) INTO v_definition;

  v_old:=$slow_fall_declarations$  v_deflect_window_id uuid;$slow_fall_declarations$;
  v_new:=v_old||E'\n  v_slowfall_effect jsonb;\n'
    ||E'  v_slowfall_target gm_combat.combatant_states%ROWTYPE;\n'
    ||E'  v_slowfall_reaction gm_combat.combatant_reaction_states%ROWTYPE;\n'
    ||E'  v_slowfall_window gm_combat.slow_fall_windows_2014%ROWTYPE;\n'
    ||E'  v_slowfall_level integer;\n'
    ||E'  v_slowfall_distance integer;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'SLOW_FALL_COMBAT_EFFECT_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Source-key replay runs before the encounter revision guard, because a
  -- reaction decision itself advances the encounter revision.
  v_old:=$slow_fall_replay_anchor$  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id
   FOR UPDATE;$slow_fall_replay_anchor$;
  v_new:=$slow_fall_replay_replacement$
  IF nullif(current_setting('gm_combat.slow_fall_window_id',true),'') IS NULL THEN
    SELECT value INTO v_slowfall_effect
      FROM jsonb_array_elements(p_effects)
     WHERE value->>'type'='damage' AND value ? 'fall_context'
     LIMIT 1;
    IF v_slowfall_effect IS NOT NULL THEN
      SELECT * INTO v_slowfall_window
        FROM gm_combat.slow_fall_windows_2014
       WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key
       FOR UPDATE;
      IF FOUND THEN
        IF v_slowfall_window.source_effect IS DISTINCT FROM v_slowfall_effect
           OR v_slowfall_window.target_actor_id IS DISTINCT FROM v_slowfall_effect->>'target_actor_id' THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
            'error_code','SLOW_FALL_SOURCE_KEY_REUSED');
        END IF;
        IF v_slowfall_window.status='pending' THEN
          RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','pending_reaction',
            'feature_key','slow_fall','window_id',v_slowfall_window.window_id,
            'target_actor_id',v_slowfall_window.target_actor_id,
            'damage_held',v_slowfall_window.incoming_damage,
            'fall_distance_ft',v_slowfall_window.fall_distance_ft,
            'maximum_reduction',5*v_slowfall_window.monk_level,
            'stage',v_slowfall_window.status);
        END IF;
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','duplicate',
          'feature_key','slow_fall','window_id',v_slowfall_window.window_id,
          'stage',v_slowfall_window.status,'result',v_slowfall_window.result);
      END IF;
    END IF;
  END IF;

$slow_fall_replay_replacement$||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'SLOW_FALL_SOURCE_REPLAY_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Do not allow a second damage command to pass an unresolved Slow Fall
  -- choice. The decision command is allowed only for its own window ID.
  v_old:=$slow_fall_pending_guard_anchor$  IF NOT EXISTS (SELECT 1 FROM gm_combat.combatant_states WHERE encounter_id=p_encounter_id) THEN$slow_fall_pending_guard_anchor$;
  v_new:=$slow_fall_pending_guard_replacement$
  SELECT * INTO v_slowfall_window
    FROM gm_combat.slow_fall_windows_2014
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND status='pending'
   FOR UPDATE;
  IF FOUND
     AND current_setting('gm_combat.slow_fall_window_id',true) IS DISTINCT FROM v_slowfall_window.window_id::text
     AND v_slowfall_window.source_idempotency_key IS DISTINCT FROM p_idempotency_key THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','SLOW_FALL_REACTION_PENDING','window_id',v_slowfall_window.window_id);
  END IF;

$slow_fall_pending_guard_replacement$||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'SLOW_FALL_PENDING_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- Preflight the explicitly tagged fall before the generic damage loop.
  -- If the target cannot take a reaction, the original damage proceeds normally.
  v_old:=$slow_fall_preflight_anchor$  FOR v_effect IN SELECT value FROM jsonb_array_elements(p_effects)$slow_fall_preflight_anchor$;
  v_new:=$slow_fall_preflight_replacement$
  IF nullif(current_setting('gm_combat.slow_fall_window_id',true),'') IS NULL THEN
    SELECT value INTO v_slowfall_effect
      FROM jsonb_array_elements(p_effects)
     WHERE value->>'type'='damage' AND value ? 'fall_context'
     LIMIT 1;
  END IF;
  IF v_slowfall_effect IS NOT NULL
     AND nullif(current_setting('gm_combat.slow_fall_window_id',true),'') IS NULL THEN
    IF jsonb_array_length(p_effects)<>1
       OR v_slowfall_effect->>'type'<>'damage'
       OR lower(coalesce(v_slowfall_effect->>'damage_type',''))<>'bludgeoning'
       OR coalesce(v_slowfall_effect->>'amount','') !~ '^[0-9]{1,5}$'
       OR jsonb_typeof(v_slowfall_effect->'fall_context') IS DISTINCT FROM 'object'
       OR v_slowfall_effect #>> '{fall_context,kind}' IS DISTINCT FROM 'fall_damage'
       OR coalesce(v_slowfall_effect #>> '{fall_context,fall_distance_ft}','') !~ '^[0-9]{1,5}$'
       OR (v_slowfall_effect #>> '{fall_context,fall_distance_ft}')::integer NOT BETWEEN 10 AND 10000 THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
        'error_code','SLOW_FALL_DAMAGE_CONTEXT_INVALID');
    END IF;

    v_slowfall_distance:=(v_slowfall_effect #>> '{fall_context,fall_distance_ft}')::integer;
    SELECT * INTO v_slowfall_target
      FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id
       AND actor_id=v_slowfall_effect->>'target_actor_id'
     FOR UPDATE;
    IF FOUND
       AND v_slowfall_target.actor_type='player'
       AND translate(lower(coalesce(v_slowfall_target.sheet_snapshot->>'class','')),'çğıöşü','cgiosu') IN ('monk','kesis')
       AND coalesce(v_slowfall_target.sheet_snapshot->>'level','') ~ '^[4-9][0-9]?$'
       AND (v_slowfall_target.sheet_snapshot->>'level')::integer BETWEEN 4 AND 20
       AND v_slowfall_target.hit_points>0
       AND NOT EXISTS (
         SELECT 1 FROM jsonb_array_elements(coalesce(v_slowfall_target.conditions,'[]'::jsonb)) c(value)
          WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
            IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
       ) THEN
      SELECT * INTO v_slowfall_reaction
        FROM gm_combat.combatant_reaction_states
       WHERE room_id=p_room_id AND encounter_id=p_encounter_id
         AND actor_id=v_slowfall_target.actor_id
       FOR UPDATE;
      IF FOUND AND v_slowfall_reaction.reaction_available THEN
        v_slowfall_level:=(v_slowfall_target.sheet_snapshot->>'level')::integer;
        v_slowfall_window.window_id:=gen_random_uuid();
        INSERT INTO gm_combat.slow_fall_windows_2014(
          window_id,room_id,encounter_id,target_actor_id,source_actor_id,
          source_idempotency_key,source_effect,fall_distance_ft,incoming_damage,expected_revision
        ) VALUES (
          v_slowfall_window.window_id,p_room_id,p_encounter_id,
          v_slowfall_target.actor_id,
          nullif(v_slowfall_effect->>'source_actor_id',''),
          p_idempotency_key,v_slowfall_effect,v_slowfall_distance,
          (v_slowfall_effect->>'amount')::integer,p_expected_revision
        );
        RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','pending_reaction',
          'feature_key','slow_fall','window_id',v_slowfall_window.window_id,
          'target_actor_id',v_slowfall_target.actor_id,
          'damage_held',(v_slowfall_effect->>'amount')::integer,
          'fall_distance_ft',v_slowfall_distance,
          'maximum_reduction',5*v_slowfall_level,
          'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
            'action','wait_for_defender_reaction','retry_after_ms',null));
      END IF;
    END IF;
  END IF;

$slow_fall_preflight_replacement$||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'SLOW_FALL_PREFLIGHT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_slow_fall_combat_effects$;

CREATE OR REPLACE FUNCTION public.s02_get_pending_slow_fall_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.slow_fall_windows_2014%ROWTYPE;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SLOW_FALL_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_SLOW_FALL_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.slow_fall_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status='pending'
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  RETURN jsonb_build_object(
    'status','pending','window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'fall_distance_ft',v_window.fall_distance_ft,
    'incoming_damage',v_window.incoming_damage,
    'maximum_reduction',(
      SELECT 5*(c.sheet_snapshot->>'level')::integer
        FROM gm_combat.combatant_states c
       WHERE c.room_id=v_room.id AND c.encounter_id=v_window.encounter_id
         AND c.actor_id=v_member::text
    )
  );
END;
$fn$;
ALTER FUNCTION public.s02_get_pending_slow_fall_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_slow_fall_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_slow_fall_2014(text,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.s02_resolve_slow_fall_2014(
  p_code text,p_invite text,p_window_id uuid,p_decision text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.slow_fall_windows_2014%ROWTYPE;
  v_monk gm_combat.combatant_states%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_level integer;
  v_reduction integer:=0;
  v_damage_after integer;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_old_role text;
  v_old_window_id text;
  v_command_id uuid:=gen_random_uuid();
  v_operation_id uuid:=gen_random_uuid();
  v_request_id uuid:=gen_random_uuid();
  v_key text;
  v_digest text;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_SLOW_FALL_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('use','pass') THEN
    RAISE EXCEPTION 'S02_SLOW_FALL_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_SLOW_FALL_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window
    FROM gm_combat.slow_fall_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','SLOW_FALL_WINDOW_NOT_FOUND');
  END IF;
  IF v_window.status<>'pending' THEN
    IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
      RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
    END IF;
    RETURN jsonb_build_object('status','conflict','error_code','SLOW_FALL_WINDOW_ALREADY_RESOLVED');
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active'
     OR v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','SLOW_FALL_ENCOUNTER_REVISION_CHANGED');
  END IF;
  SELECT * INTO v_monk FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player'
   FOR UPDATE;
  IF NOT FOUND OR v_monk.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','SLOW_FALL_MONK_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_monk.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[4-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','SLOW_FALL_PLAYER_BINDING_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 4 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','SLOW_FALL_LEVEL_INVALID');
  END IF;
  IF p_decision='use' THEN
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_monk.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) THEN
      RETURN jsonb_build_object('status','rejected','error_code','SLOW_FALL_INCAPACITATED');
    END IF;
    SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
     WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
       AND actor_id=v_member::text
     FOR UPDATE;
    IF NOT FOUND OR NOT v_reaction.reaction_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','SLOW_FALL_REACTION_UNAVAILABLE');
    END IF;
    v_reduction:=least(v_window.incoming_damage,5*v_level);
  END IF;
  v_damage_after:=greatest(0,v_window.incoming_damage-v_reduction);
  v_effect:=(v_window.source_effect-'fall_context')
    ||jsonb_build_object('amount',v_damage_after);
  v_effects:=jsonb_build_array(v_effect);
  v_key:='slow-fall:'||p_window_id::text||':damage';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');

  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_window_id:=nullif(current_setting('gm_combat.slow_fall_window_id',true),'');
  PERFORM set_config('gm_combat.slow_fall_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,
    v_command_id,v_operation_id,v_request_id,v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.slow_fall_window_id',coalesce(v_old_window_id,''),true);
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RETURN v_result;
  END IF;

  IF p_decision='use' THEN
    UPDATE gm_combat.combatant_reaction_states
       SET reaction_available=false,last_spent_at=clock_timestamp(),
           revision=revision+1,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
       AND actor_id=v_member::text AND reaction_available=true;
    IF NOT FOUND THEN RAISE EXCEPTION 'SLOW_FALL_REACTION_ATOMIC_SPEND_FAILED'; END IF;
  END IF;
  v_result:=jsonb_build_object(
    'decision',p_decision,'incoming_damage',v_window.incoming_damage,
    'fall_distance_ft',v_window.fall_distance_ft,
    'maximum_reduction',5*v_level,'damage_reduction',v_reduction,
    'damage_after_reduction',v_damage_after,
    'reaction_spent',p_decision='use','combat_result',v_result,
    'resulting_revision',v_result->'resulting_revision'
  );
  UPDATE gm_combat.slow_fall_windows_2014
     SET status=CASE WHEN p_decision='use' THEN 'used' ELSE 'passed' END,
         last_decision=p_decision,damage_reduction=v_reduction,
         damage_after_reduction=v_damage_after,result=v_result,
         expected_revision=coalesce((v_result->>'resulting_revision')::bigint,v_encounter.revision),
         updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object(
    'status',CASE WHEN p_decision='use' THEN 'used' ELSE 'passed' END,
    'window_id',p_window_id,'result',v_result
  );
END;
$fn$;

ALTER FUNCTION public.s02_resolve_slow_fall_2014(text,text,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_slow_fall_2014(text,text,uuid,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_slow_fall_2014(text,text,uuid,text) TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
