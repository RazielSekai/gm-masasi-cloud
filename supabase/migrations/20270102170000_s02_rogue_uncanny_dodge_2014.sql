-- D&D 5e 2014 Rogue Uncanny Dodge.
-- Hold damage from an explicit, server-owned attack hit until the target Rogue
-- chooses to spend its reaction to halve the damage or to take the full damage.
BEGIN;

CREATE TABLE gm_combat.uncanny_dodge_windows_2014 (
  window_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL,
  encounter_id uuid NOT NULL,
  target_actor_id text NOT NULL,
  attacker_actor_id text NOT NULL,
  source_kind text NOT NULL CHECK (source_kind IN ('s02_attack','gm_effect')),
  attack_receipt_id uuid,
  source_idempotency_key text,
  source_effect jsonb NOT NULL,
  incoming_damage integer NOT NULL CHECK (incoming_damage BETWEEN 0 AND 99999),
  damage_type text NOT NULL CHECK (damage_type IN (
    'acid','bludgeoning','cold','fire','force','lightning',
    'necrotic','piercing','poison','psychic','radiant','slashing','thunder'
  )),
  magical boolean NOT NULL DEFAULT false,
  attack_kind text NOT NULL CHECK (attack_kind IN ('weapon_attack','spell_attack')),
  expected_revision bigint NOT NULL CHECK (expected_revision >= 1),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','used','passed')),
  damage_after_reduction integer CHECK (damage_after_reduction BETWEEN 0 AND 99999),
  last_decision text CHECK (last_decision IS NULL OR last_decision IN ('use','pass')),
  result jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT uncanny_dodge_encounter_fk FOREIGN KEY (encounter_id)
    REFERENCES gm_combat.encounters(encounter_id) ON DELETE CASCADE
);

CREATE UNIQUE INDEX uncanny_dodge_attack_receipt_unique_2014
  ON gm_combat.uncanny_dodge_windows_2014(attack_receipt_id)
  WHERE attack_receipt_id IS NOT NULL;
CREATE UNIQUE INDEX uncanny_dodge_effect_key_unique_2014
  ON gm_combat.uncanny_dodge_windows_2014(room_id,source_idempotency_key)
  WHERE source_idempotency_key IS NOT NULL;
CREATE UNIQUE INDEX uncanny_dodge_one_open_window_2014
  ON gm_combat.uncanny_dodge_windows_2014(encounter_id)
  WHERE status='pending';
CREATE INDEX uncanny_dodge_target_pending_2014
  ON gm_combat.uncanny_dodge_windows_2014(room_id,target_actor_id,status,created_at DESC);

ALTER TABLE gm_combat.uncanny_dodge_windows_2014 OWNER TO postgres;
ALTER TABLE gm_combat.uncanny_dodge_windows_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.uncanny_dodge_windows_2014 FROM PUBLIC,anon,authenticated,service_role;
COMMENT ON TABLE gm_combat.uncanny_dodge_windows_2014 IS
  'Server-owned D&D 5e 2014 Uncanny Dodge reaction windows. Attack damage is held until the target Rogue resolves the reaction.';

-- Sight is fail-closed: no token, unsupported scene geometry, blocked LOS,
-- invisible/hidden attacker or blinded target means the Rogue cannot see the attacker.
CREATE OR REPLACE FUNCTION gm_scene.uncanny_dodge_attacker_visible_2014(
  p_room_id uuid,
  p_encounter_id uuid,
  p_attacker_actor_id text,
  p_target_actor_id text
) RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat
AS $function$
DECLARE
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
BEGIN
  IF p_room_id IS NULL OR p_encounter_id IS NULL
     OR nullif(p_attacker_actor_id,'') IS NULL
     OR nullif(p_target_actor_id,'') IS NULL
     OR p_attacker_actor_id=p_target_actor_id THEN
    RETURN false;
  END IF;

  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  IF NOT FOUND OR v_attacker.hit_points<=0
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(coalesce(v_attacker.conditions,'[]'::jsonb)) c(value)
        WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
          IN ('invisible','hidden')
     ) THEN
    RETURN false;
  END IF;

  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_target_actor_id;
  IF NOT FOUND OR v_target.hit_points<=0
     OR EXISTS (
       SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) c(value)
        WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
          IN ('blinded','incapacitated','unconscious','paralyzed','petrified','stunned')
     ) THEN
    RETURN false;
  END IF;

  -- Reuse the shared 2014 visibility/line-of-sight resolver. With no tactical
  -- grid it preserves the table's established visibility contract; with a
  -- grid it fails closed when either token is missing or line of sight is blocked.
  RETURN gm_scene.combatant_can_see_actor_2014(
    p_room_id,p_encounter_id,p_target_actor_id,p_attacker_actor_id
  );
END;
$function$;

ALTER FUNCTION gm_scene.uncanny_dodge_attacker_visible_2014(uuid,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.uncanny_dodge_attacker_visible_2014(uuid,uuid,text,text)
  FROM PUBLIC,anon,authenticated,service_role;

-- Add server-side attack interception to the single authoritative damage owner.
DO $patch_uncanny_dodge_effect_owner$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
  );

  v_old:='  v_now timestamptz := clock_timestamp();';
  v_new:=v_old
    ||E'\n  v_uncanny_effect jsonb;'
    ||E'\n  v_uncanny_target gm_combat.combatant_states%ROWTYPE;'
    ||E'\n  v_uncanny_attacker gm_combat.combatant_states%ROWTYPE;'
    ||E'\n  v_uncanny_reaction gm_combat.combatant_reaction_states%ROWTYPE;'
    ||E'\n  v_uncanny_window gm_combat.uncanny_dodge_windows_2014%ROWTYPE;'
    ||E'\n  v_uncanny_window_id uuid;'
    ||E'\n  v_uncanny_level integer;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_UNCANNY_DODGE_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  FOR v_effect IN SELECT value FROM jsonb_array_elements(p_effects)\n';
  v_new:=E'  -- An open reaction window blocks other effects in this encounter until resolved.\n'
    ||E'  IF nullif(current_setting(''gm_combat.uncanny_dodge_window_id'',true),'''') IS NULL THEN\n'
    ||E'    SELECT * INTO v_uncanny_window FROM gm_combat.uncanny_dodge_windows_2014\n'
    ||E'     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND status=''pending'' FOR UPDATE;\n'
    ||E'    IF FOUND AND v_uncanny_window.window_id::text IS DISTINCT FROM current_setting(''gm_combat.uncanny_dodge_window_id'',true)\n'
    ||E'       AND v_uncanny_window.source_idempotency_key IS DISTINCT FROM p_idempotency_key THEN\n'
    ||E'      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n'
    ||E'        ''error_code'',''UNCANNY_DODGE_REACTION_PENDING'',''window_id'',v_uncanny_window.window_id);\n'
    ||E'    END IF;\n'
    ||E'  END IF;\n'
    ||E'\n'
    ||E'  IF nullif(current_setting(''gm_combat.uncanny_dodge_window_id'',true),'''') IS NULL THEN\n'
    ||E'    SELECT value INTO v_uncanny_effect FROM jsonb_array_elements(p_effects)\n'
    ||E'     WHERE value->>''type''=''damage'' AND jsonb_typeof(value->''attack_context'')=''object''\n'
    ||E'       AND coalesce(value #>> ''{attack_context,kind}'','''') IN (''weapon_attack'',''spell_attack'')\n'
    ||E'       AND coalesce(value #>> ''{attack_context,hit}'',''false'')=''true'' LIMIT 1;\n'
    ||E'    IF v_uncanny_effect IS NOT NULL THEN\n'
    ||E'      IF jsonb_array_length(p_effects)<>1\n'
    ||E'         OR nullif(v_uncanny_effect->>''source_actor_id'','''') IS NULL\n'
    ||E'         OR coalesce(v_uncanny_effect->>''amount'','''') !~ ''^[0-9]{1,5}$''\n'
    ||E'         OR v_uncanny_effect->>''damage_type'' NOT IN (''acid'',''bludgeoning'',''cold'',''fire'',''force'',''lightning'',\n'
    ||E'           ''necrotic'',''piercing'',''poison'',''psychic'',''radiant'',''slashing'',''thunder'') THEN\n'
    ||E'        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n'
    ||E'          ''error_code'',''UNCANNY_DODGE_ATTACK_CONTEXT_INVALID'');\n'
    ||E'      END IF;\n'
    ||E'      SELECT * INTO v_uncanny_window FROM gm_combat.uncanny_dodge_windows_2014\n'
    ||E'       WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n'
    ||E'      IF FOUND THEN\n'
    ||E'        IF v_uncanny_window.source_effect IS DISTINCT FROM v_uncanny_effect\n'
    ||E'           OR v_uncanny_window.target_actor_id IS DISTINCT FROM v_uncanny_effect->>''target_actor_id'' THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n'
    ||E'            ''error_code'',''UNCANNY_DODGE_SOURCE_KEY_REUSED'');\n'
    ||E'        END IF;\n'
    ||E'        IF v_uncanny_window.status=''pending'' THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n'
    ||E'            ''feature_key'',''uncanny_dodge'',''window_id'',v_uncanny_window.window_id,\n'
    ||E'            ''target_actor_id'',v_uncanny_window.target_actor_id,\n'
    ||E'            ''damage_held'',v_uncanny_window.incoming_damage);\n'
    ||E'        END IF;\n'
    ||E'        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n'
    ||E'          ''feature_key'',''uncanny_dodge'',''window_id'',v_uncanny_window.window_id,\n'
    ||E'          ''stage'',v_uncanny_window.status,''result'',v_uncanny_window.result);\n'
    ||E'      END IF;\n'
    ||E'      SELECT * INTO v_uncanny_target FROM gm_combat.combatant_states\n'
    ||E'       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n'
    ||E'         AND actor_id=v_uncanny_effect->>''target_actor_id'' FOR UPDATE;\n'
    ||E'      SELECT * INTO v_uncanny_attacker FROM gm_combat.combatant_states\n'
    ||E'       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n'
    ||E'         AND actor_id=v_uncanny_effect->>''source_actor_id'' FOR SHARE;\n'
    ||E'      IF FOUND AND v_uncanny_target.actor_type=''player'' AND v_uncanny_target.hit_points>0\n'
    ||E'         AND translate(lower(coalesce(v_uncanny_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''rogue'',''duzenbaz'')\n'
    ||E'         AND coalesce(v_uncanny_target.sheet_snapshot->>''level'','''') ~ ''^[0-9]{1,2}$''\n'
    ||E'         AND (v_uncanny_target.sheet_snapshot->>''level'')::integer BETWEEN 5 AND 20\n'
    ||E'         AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_uncanny_target.conditions,''[]''::jsonb)) c(value)\n'
    ||E'           WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n'
    ||E'             IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned''))\n'
    ||E'         AND gm_scene.uncanny_dodge_attacker_visible_2014(p_room_id,p_encounter_id,\n'
    ||E'           v_uncanny_effect->>''source_actor_id'',v_uncanny_effect->>''target_actor_id'') THEN\n'
    ||E'        SELECT * INTO v_uncanny_reaction FROM gm_combat.combatant_reaction_states\n'
    ||E'         WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n'
    ||E'           AND actor_id=v_uncanny_target.actor_id FOR UPDATE;\n'
    ||E'        IF FOUND AND v_uncanny_reaction.reaction_available THEN\n'
    ||E'          v_uncanny_window_id:=gen_random_uuid();\n'
    ||E'          INSERT INTO gm_combat.uncanny_dodge_windows_2014(\n'
    ||E'            window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n'
    ||E'            attack_receipt_id,source_idempotency_key,source_effect,incoming_damage,\n'
    ||E'            damage_type,magical,attack_kind,expected_revision\n'
    ||E'          ) VALUES (v_uncanny_window_id,p_room_id,p_encounter_id,v_uncanny_target.actor_id,\n'
    ||E'            v_uncanny_attacker.actor_id,\n'
    ||E'            CASE WHEN coalesce(v_uncanny_effect #>> ''{attack_context,receipt_id}'','''') ~ ''^[0-9a-f-]{36}$'' THEN ''s02_attack'' ELSE ''gm_effect'' END,\n'
    ||E'            CASE WHEN coalesce(v_uncanny_effect #>> ''{attack_context,receipt_id}'','''') ~ ''^[0-9a-f-]{36}$''\n'
    ||E'              THEN (v_uncanny_effect #>> ''{attack_context,receipt_id}'')::uuid ELSE NULL END,\n'
    ||E'            p_idempotency_key,v_uncanny_effect,(v_uncanny_effect->>''amount'')::integer,\n'
    ||E'            lower(v_uncanny_effect->>''damage_type''),coalesce((v_uncanny_effect->>''magical'')::boolean,false),\n'
    ||E'            v_uncanny_effect #>> ''{attack_context,kind}'',p_expected_revision);\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n'
    ||E'            ''feature_key'',''uncanny_dodge'',''window_id'',v_uncanny_window_id,\n'
    ||E'            ''target_actor_id'',v_uncanny_target.actor_id,\n'
    ||E'            ''damage_held'',(v_uncanny_effect->>''amount'')::integer,\n'
    ||E'            ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n'
    ||E'              ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n'
    ||E'        END IF;\n'
    ||E'      END IF;\n'
    ||E'    END IF;\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_UNCANNY_DODGE_INTERCEPT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='(SELECT count(*) FROM jsonb_object_keys(v_effect)) NOT BETWEEN 3 AND 7';
  v_new:='(SELECT count(*) FROM jsonb_object_keys(v_effect)) NOT BETWEEN 3 AND 8';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_UNCANNY_DODGE_EFFECT_KEY_COUNT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_uncanny_dodge_effect_owner$;

-- S-02 weapon attacks are marked by the trusted roll/receipt path, never by browser data.
DO $patch_s02_weapon_attack_uncanny_dodge$
DECLARE
  v_definition text;
  v_old text:=E'  v_result:=public.gm_v5_apply_combat_effects_v1(\n';
  v_new text:=E'  IF v_hit AND NOT v_monk_flurry THEN\n'
    ||E'    v_effects:=jsonb_set(v_effects,''{0,attack_context}'',\n'
    ||E'      jsonb_build_object(''kind'',''weapon_attack'',''hit'',true,''receipt_id'',p_receipt_id),true);\n'
    ||E'  END IF;\n'
    ||v_old;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_S02_UNCANNY_DODGE_ATTACK_CONTEXT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_s02_weapon_attack_uncanny_dodge$;

-- Authenticated players can read and resolve only a reaction window targeting their own S-02 member.
CREATE OR REPLACE FUNCTION public.s02_get_pending_uncanny_dodge_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.uncanny_dodge_windows_2014%ROWTYPE;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.uncanny_dodge_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status='pending'
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  RETURN jsonb_build_object(
    'status','pending','window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),'Saldıran yaratık'),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'attack_kind',v_window.attack_kind
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_uncanny_dodge_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_uncanny_dodge_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_uncanny_dodge_2014(text,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.s02_resolve_uncanny_dodge_2014(
  p_code text,p_invite text,p_window_id uuid,p_decision text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.uncanny_dodge_windows_2014%ROWTYPE;
  v_rogue gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_damage_after integer;
  v_status text;
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
  v_request_id uuid:=gen_random_uuid();
  v_key text;
  v_digest text;
  v_old_role text;
  v_old_window_id text;
  v_attack_result jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('use','pass') THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window FROM gm_combat.uncanny_dodge_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','UNCANNY_DODGE_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','UNCANNY_DODGE_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_rogue FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_rogue.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','UNCANNY_DODGE_ROGUE_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_rogue.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('rogue','duzenbaz')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$'
     OR (v_binding.approved_sheet->>'level')::integer NOT BETWEEN 5 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','UNCANNY_DODGE_BINDING_INVALID');
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_rogue.conditions,'[]'::jsonb)) c(value)
     WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
       IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','UNCANNY_DODGE_INCAPACITATED');
  END IF;
  IF v_window.status<>'pending' THEN
    IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
      RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
    END IF;
    RETURN jsonb_build_object('status','conflict','error_code','UNCANNY_DODGE_WINDOW_ALREADY_RESOLVED');
  END IF;
  IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','UNCANNY_DODGE_ENCOUNTER_REVISION_CHANGED');
  END IF;

  IF p_decision='use' THEN
    SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
     WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
       AND actor_id=v_member::text FOR UPDATE;
    IF NOT FOUND OR NOT v_reaction.reaction_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','UNCANNY_DODGE_REACTION_UNAVAILABLE');
    END IF;
    v_damage_after:=floor(v_window.incoming_damage::numeric/2)::integer;
  ELSE
    v_damage_after:=v_window.incoming_damage;
  END IF;

  v_effect:=(v_window.source_effect-'attack_context')
    ||jsonb_build_object('amount',v_damage_after);
  v_effects:=jsonb_build_array(v_effect);
  v_key:='uncanny-dodge:'||p_window_id::text||':damage';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_window_id:=nullif(current_setting('gm_combat.uncanny_dodge_window_id',true),'');
  PERFORM set_config('gm_combat.uncanny_dodge_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.uncanny_dodge_window_id',coalesce(v_old_window_id,''),true);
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
    IF NOT FOUND THEN RAISE EXCEPTION 'UNCANNY_DODGE_REACTION_ATOMIC_SPEND_FAILED'; END IF;
  END IF;

  v_status:=CASE WHEN p_decision='use' THEN 'used' ELSE 'passed' END;
  v_result:=jsonb_build_object(
    'decision',p_decision,'incoming_damage',v_window.incoming_damage,
    'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
    'reaction_spent',p_decision='use','attack_kind',v_window.attack_kind,
    'combat_result',v_result,'resulting_revision',v_result->'resulting_revision'
  );

  IF v_window.source_kind='s02_attack' THEN
    SELECT result INTO v_attack_result FROM gm_s02.receipts
     WHERE id=v_window.attack_receipt_id AND room_id=v_room.id FOR UPDATE;
    UPDATE gm_s02.receipts
       SET v5_combat_applied_at=clock_timestamp(),
           v5_combat_operation_id=v_operation_id,
           v5_combat_apply_result=jsonb_build_object(
             'contract_version','GM_OWNER_RESULT_V1','status','committed',
             'receipt_id',v_window.attack_receipt_id,'attack_outcome','hit',
             'attack_result',v_attack_result,'combat_result',v_result->'combat_result',
             'uncanny_dodge',v_result,
             'resulting_revision',v_result->'resulting_revision',
             'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
               'action','query_operation','retry_after_ms',0)
           )
     WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
       AND v5_combat_operation_id IS NULL;
    IF NOT FOUND THEN RAISE EXCEPTION 'UNCANNY_DODGE_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
  END IF;

  UPDATE gm_combat.uncanny_dodge_windows_2014
     SET status=v_status,last_decision=p_decision,
         damage_after_reduction=v_damage_after,result=v_result,updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_uncanny_dodge_2014(text,text,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_uncanny_dodge_2014(text,text,uuid,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_uncanny_dodge_2014(text,text,uuid,text) TO authenticated;

COMMIT;
'\n'
    ||E'         OR (v_uncanny_effect->>''amount'')::integer<=0\n'
    ||E'         OR v_uncanny_effect->>''damage_type'' NOT IN (''acid'',''bludgeoning'',''cold'',''fire'',''force'',''lightning'',\n'
    ||E'           ''necrotic'',''piercing'',''poison'',''psychic'',''radiant'',''slashing'',''thunder'') THEN\n'
    ||E'        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n'
    ||E'          ''error_code'',''UNCANNY_DODGE_ATTACK_CONTEXT_INVALID'');\n'
    ||E'      END IF;\n'
    ||E'      SELECT * INTO v_uncanny_window FROM gm_combat.uncanny_dodge_windows_2014\n'
    ||E'       WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n'
    ||E'      IF FOUND THEN\n'
    ||E'        IF v_uncanny_window.source_effect IS DISTINCT FROM v_uncanny_effect\n'
    ||E'           OR v_uncanny_window.target_actor_id IS DISTINCT FROM v_uncanny_effect->>''target_actor_id'' THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n'
    ||E'            ''error_code'',''UNCANNY_DODGE_SOURCE_KEY_REUSED'');\n'
    ||E'        END IF;\n'
    ||E'        IF v_uncanny_window.status=''pending'' THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n'
    ||E'            ''feature_key'',''uncanny_dodge'',''window_id'',v_uncanny_window.window_id,\n'
    ||E'            ''target_actor_id'',v_uncanny_window.target_actor_id,\n'
    ||E'            ''damage_held'',v_uncanny_window.incoming_damage);\n'
    ||E'        END IF;\n'
    ||E'        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n'
    ||E'          ''feature_key'',''uncanny_dodge'',''window_id'',v_uncanny_window.window_id,\n'
    ||E'          ''stage'',v_uncanny_window.status,''result'',v_uncanny_window.result);\n'
    ||E'      END IF;\n'
    ||E'      SELECT * INTO v_uncanny_target FROM gm_combat.combatant_states\n'
    ||E'       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n'
    ||E'         AND actor_id=v_uncanny_effect->>''target_actor_id'' FOR UPDATE;\n'
    ||E'      SELECT * INTO v_uncanny_attacker FROM gm_combat.combatant_states\n'
    ||E'       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n'
    ||E'         AND actor_id=v_uncanny_effect->>''source_actor_id'' FOR SHARE;\n'
    ||E'      IF FOUND AND v_uncanny_target.actor_type=''player'' AND v_uncanny_target.hit_points>0\n'
    ||E'         AND translate(lower(coalesce(v_uncanny_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''rogue'',''duzenbaz'')\n'
    ||E'         AND coalesce(v_uncanny_target.sheet_snapshot->>''level'','''') ~ ''^[0-9]{1,2}$''\n'
    ||E'         AND (v_uncanny_target.sheet_snapshot->>''level'')::integer BETWEEN 5 AND 20\n'
    ||E'         AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_uncanny_target.conditions,''[]''::jsonb)) c(value)\n'
    ||E'           WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n'
    ||E'             IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned''))\n'
    ||E'         AND gm_scene.uncanny_dodge_attacker_visible_2014(p_room_id,p_encounter_id,\n'
    ||E'           v_uncanny_effect->>''source_actor_id'',v_uncanny_effect->>''target_actor_id'') THEN\n'
    ||E'        SELECT * INTO v_uncanny_reaction FROM gm_combat.combatant_reaction_states\n'
    ||E'         WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n'
    ||E'           AND actor_id=v_uncanny_target.actor_id FOR UPDATE;\n'
    ||E'        IF FOUND AND v_uncanny_reaction.reaction_available THEN\n'
    ||E'          v_uncanny_window_id:=gen_random_uuid();\n'
    ||E'          INSERT INTO gm_combat.uncanny_dodge_windows_2014(\n'
    ||E'            window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n'
    ||E'            attack_receipt_id,source_idempotency_key,source_effect,incoming_damage,\n'
    ||E'            damage_type,magical,attack_kind,expected_revision\n'
    ||E'          ) VALUES (v_uncanny_window_id,p_room_id,p_encounter_id,v_uncanny_target.actor_id,\n'
    ||E'            v_uncanny_attacker.actor_id,\n'
    ||E'            CASE WHEN coalesce(v_uncanny_effect #>> ''{attack_context,receipt_id}'','''') ~ ''^[0-9a-f-]{36}$'' THEN ''s02_attack'' ELSE ''gm_effect'' END,\n'
    ||E'            CASE WHEN coalesce(v_uncanny_effect #>> ''{attack_context,receipt_id}'','''') ~ ''^[0-9a-f-]{36}$''\n'
    ||E'              THEN (v_uncanny_effect #>> ''{attack_context,receipt_id}'')::uuid ELSE NULL END,\n'
    ||E'            p_idempotency_key,v_uncanny_effect,(v_uncanny_effect->>''amount'')::integer,\n'
    ||E'            lower(v_uncanny_effect->>''damage_type''),coalesce((v_uncanny_effect->>''magical'')::boolean,false),\n'
    ||E'            v_uncanny_effect #>> ''{attack_context,kind}'',p_expected_revision);\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n'
    ||E'            ''feature_key'',''uncanny_dodge'',''window_id'',v_uncanny_window_id,\n'
    ||E'            ''target_actor_id'',v_uncanny_target.actor_id,\n'
    ||E'            ''damage_held'',(v_uncanny_effect->>''amount'')::integer,\n'
    ||E'            ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n'
    ||E'              ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n'
    ||E'        END IF;\n'
    ||E'      END IF;\n'
    ||E'    END IF;\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_UNCANNY_DODGE_INTERCEPT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='(SELECT count(*) FROM jsonb_object_keys(v_effect)) NOT BETWEEN 3 AND 7';
  v_new:='(SELECT count(*) FROM jsonb_object_keys(v_effect)) NOT BETWEEN 3 AND 8';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_UNCANNY_DODGE_EFFECT_KEY_COUNT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_uncanny_dodge_effect_owner$;

-- S-02 weapon attacks are marked by the trusted roll/receipt path, never by browser data.
DO $patch_s02_weapon_attack_uncanny_dodge$
DECLARE
  v_definition text;
  v_old text:=E'  v_result:=public.gm_v5_apply_combat_effects_v1(\n';
  v_new text:=E'  IF v_hit AND NOT v_monk_flurry THEN\n'
    ||E'    v_effects:=jsonb_set(v_effects,''{0,attack_context}'',\n'
    ||E'      jsonb_build_object(''kind'',''weapon_attack'',''hit'',true,''receipt_id'',p_receipt_id),true);\n'
    ||E'  END IF;\n'
    ||v_old;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_S02_UNCANNY_DODGE_ATTACK_CONTEXT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_s02_weapon_attack_uncanny_dodge$;

-- Authenticated players can read and resolve only a reaction window targeting their own S-02 member.
CREATE OR REPLACE FUNCTION public.s02_get_pending_uncanny_dodge_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.uncanny_dodge_windows_2014%ROWTYPE;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.uncanny_dodge_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status='pending'
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  RETURN jsonb_build_object(
    'status','pending','window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),'Saldıran yaratık'),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'attack_kind',v_window.attack_kind
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_uncanny_dodge_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_uncanny_dodge_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_uncanny_dodge_2014(text,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.s02_resolve_uncanny_dodge_2014(
  p_code text,p_invite text,p_window_id uuid,p_decision text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.uncanny_dodge_windows_2014%ROWTYPE;
  v_rogue gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_damage_after integer;
  v_status text;
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
  v_request_id uuid:=gen_random_uuid();
  v_key text;
  v_digest text;
  v_old_role text;
  v_old_window_id text;
  v_attack_result jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('use','pass') THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window FROM gm_combat.uncanny_dodge_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','UNCANNY_DODGE_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','UNCANNY_DODGE_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_rogue FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_rogue.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','UNCANNY_DODGE_ROGUE_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_rogue.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('rogue','duzenbaz')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$'
     OR (v_binding.approved_sheet->>'level')::integer NOT BETWEEN 5 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','UNCANNY_DODGE_BINDING_INVALID');
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_rogue.conditions,'[]'::jsonb)) c(value)
     WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
       IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','UNCANNY_DODGE_INCAPACITATED');
  END IF;
  IF v_window.status<>'pending' THEN
    IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
      RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
    END IF;
    RETURN jsonb_build_object('status','conflict','error_code','UNCANNY_DODGE_WINDOW_ALREADY_RESOLVED');
  END IF;
  IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','UNCANNY_DODGE_ENCOUNTER_REVISION_CHANGED');
  END IF;

  IF p_decision='use' THEN
    SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
     WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
       AND actor_id=v_member::text FOR UPDATE;
    IF NOT FOUND OR NOT v_reaction.reaction_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','UNCANNY_DODGE_REACTION_UNAVAILABLE');
    END IF;
    v_damage_after:=floor(v_window.incoming_damage::numeric/2)::integer;
  ELSE
    v_damage_after:=v_window.incoming_damage;
  END IF;

  v_effect:=(v_window.source_effect-'attack_context')
    ||jsonb_build_object('amount',v_damage_after);
  v_effects:=jsonb_build_array(v_effect);
  v_key:='uncanny-dodge:'||p_window_id::text||':damage';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_window_id:=nullif(current_setting('gm_combat.uncanny_dodge_window_id',true),'');
  PERFORM set_config('gm_combat.uncanny_dodge_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.uncanny_dodge_window_id',coalesce(v_old_window_id,''),true);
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
    IF NOT FOUND THEN RAISE EXCEPTION 'UNCANNY_DODGE_REACTION_ATOMIC_SPEND_FAILED'; END IF;
  END IF;

  v_status:=CASE WHEN p_decision='use' THEN 'used' ELSE 'passed' END;
  v_result:=jsonb_build_object(
    'decision',p_decision,'incoming_damage',v_window.incoming_damage,
    'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
    'reaction_spent',p_decision='use','attack_kind',v_window.attack_kind,
    'combat_result',v_result,'resulting_revision',v_result->'resulting_revision'
  );

  IF v_window.source_kind='s02_attack' THEN
    SELECT result INTO v_attack_result FROM gm_s02.receipts
     WHERE id=v_window.attack_receipt_id AND room_id=v_room.id FOR UPDATE;
    UPDATE gm_s02.receipts
       SET v5_combat_applied_at=clock_timestamp(),
           v5_combat_operation_id=v_operation_id,
           v5_combat_apply_result=jsonb_build_object(
             'contract_version','GM_OWNER_RESULT_V1','status','committed',
             'receipt_id',v_window.attack_receipt_id,'attack_outcome','hit',
             'attack_result',v_attack_result,'combat_result',v_result->'combat_result',
             'uncanny_dodge',v_result,
             'resulting_revision',v_result->'resulting_revision',
             'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
               'action','query_operation','retry_after_ms',0)
           )
     WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
       AND v5_combat_operation_id IS NULL;
    IF NOT FOUND THEN RAISE EXCEPTION 'UNCANNY_DODGE_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
  END IF;

  UPDATE gm_combat.uncanny_dodge_windows_2014
     SET status=v_status,last_decision=p_decision,
         damage_after_reduction=v_damage_after,result=v_result,updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_uncanny_dodge_2014(text,text,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_uncanny_dodge_2014(text,text,uuid,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_uncanny_dodge_2014(text,text,uuid,text) TO authenticated;

COMMIT;
'\n'
    ||E'         OR v_uncanny_effect->>''damage_type'' NOT IN (''acid'',''bludgeoning'',''cold'',''fire'',''force'',''lightning'',\n'
    ||E'           ''necrotic'',''piercing'',''poison'',''psychic'',''radiant'',''slashing'',''thunder'') THEN\n'
    ||E'        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n'
    ||E'          ''error_code'',''UNCANNY_DODGE_ATTACK_CONTEXT_INVALID'');\n'
    ||E'      END IF;\n'
    ||E'      SELECT * INTO v_uncanny_window FROM gm_combat.uncanny_dodge_windows_2014\n'
    ||E'       WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n'
    ||E'      IF FOUND THEN\n'
    ||E'        IF v_uncanny_window.source_effect IS DISTINCT FROM v_uncanny_effect\n'
    ||E'           OR v_uncanny_window.target_actor_id IS DISTINCT FROM v_uncanny_effect->>''target_actor_id'' THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n'
    ||E'            ''error_code'',''UNCANNY_DODGE_SOURCE_KEY_REUSED'');\n'
    ||E'        END IF;\n'
    ||E'        IF v_uncanny_window.status=''pending'' THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n'
    ||E'            ''feature_key'',''uncanny_dodge'',''window_id'',v_uncanny_window.window_id,\n'
    ||E'            ''target_actor_id'',v_uncanny_window.target_actor_id,\n'
    ||E'            ''damage_held'',v_uncanny_window.incoming_damage);\n'
    ||E'        END IF;\n'
    ||E'        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n'
    ||E'          ''feature_key'',''uncanny_dodge'',''window_id'',v_uncanny_window.window_id,\n'
    ||E'          ''stage'',v_uncanny_window.status,''result'',v_uncanny_window.result);\n'
    ||E'      END IF;\n'
    ||E'      SELECT * INTO v_uncanny_target FROM gm_combat.combatant_states\n'
    ||E'       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n'
    ||E'         AND actor_id=v_uncanny_effect->>''target_actor_id'' FOR UPDATE;\n'
    ||E'      SELECT * INTO v_uncanny_attacker FROM gm_combat.combatant_states\n'
    ||E'       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n'
    ||E'         AND actor_id=v_uncanny_effect->>''source_actor_id'' FOR SHARE;\n'
    ||E'      IF FOUND AND v_uncanny_target.actor_type=''player'' AND v_uncanny_target.hit_points>0\n'
    ||E'         AND translate(lower(coalesce(v_uncanny_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''rogue'',''duzenbaz'')\n'
    ||E'         AND coalesce(v_uncanny_target.sheet_snapshot->>''level'','''') ~ ''^[0-9]{1,2}$''\n'
    ||E'         AND (v_uncanny_target.sheet_snapshot->>''level'')::integer BETWEEN 5 AND 20\n'
    ||E'         AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_uncanny_target.conditions,''[]''::jsonb)) c(value)\n'
    ||E'           WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n'
    ||E'             IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned''))\n'
    ||E'         AND gm_scene.uncanny_dodge_attacker_visible_2014(p_room_id,p_encounter_id,\n'
    ||E'           v_uncanny_effect->>''source_actor_id'',v_uncanny_effect->>''target_actor_id'') THEN\n'
    ||E'        SELECT * INTO v_uncanny_reaction FROM gm_combat.combatant_reaction_states\n'
    ||E'         WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n'
    ||E'           AND actor_id=v_uncanny_target.actor_id FOR UPDATE;\n'
    ||E'        IF FOUND AND v_uncanny_reaction.reaction_available THEN\n'
    ||E'          v_uncanny_window_id:=gen_random_uuid();\n'
    ||E'          INSERT INTO gm_combat.uncanny_dodge_windows_2014(\n'
    ||E'            window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n'
    ||E'            attack_receipt_id,source_idempotency_key,source_effect,incoming_damage,\n'
    ||E'            damage_type,magical,attack_kind,expected_revision\n'
    ||E'          ) VALUES (v_uncanny_window_id,p_room_id,p_encounter_id,v_uncanny_target.actor_id,\n'
    ||E'            v_uncanny_attacker.actor_id,\n'
    ||E'            CASE WHEN coalesce(v_uncanny_effect #>> ''{attack_context,receipt_id}'','''') ~ ''^[0-9a-f-]{36}$'' THEN ''s02_attack'' ELSE ''gm_effect'' END,\n'
    ||E'            CASE WHEN coalesce(v_uncanny_effect #>> ''{attack_context,receipt_id}'','''') ~ ''^[0-9a-f-]{36}$''\n'
    ||E'              THEN (v_uncanny_effect #>> ''{attack_context,receipt_id}'')::uuid ELSE NULL END,\n'
    ||E'            p_idempotency_key,v_uncanny_effect,(v_uncanny_effect->>''amount'')::integer,\n'
    ||E'            lower(v_uncanny_effect->>''damage_type''),coalesce((v_uncanny_effect->>''magical'')::boolean,false),\n'
    ||E'            v_uncanny_effect #>> ''{attack_context,kind}'',p_expected_revision);\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n'
    ||E'            ''feature_key'',''uncanny_dodge'',''window_id'',v_uncanny_window_id,\n'
    ||E'            ''target_actor_id'',v_uncanny_target.actor_id,\n'
    ||E'            ''damage_held'',(v_uncanny_effect->>''amount'')::integer,\n'
    ||E'            ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n'
    ||E'              ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n'
    ||E'        END IF;\n'
    ||E'      END IF;\n'
    ||E'    END IF;\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_UNCANNY_DODGE_INTERCEPT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='(SELECT count(*) FROM jsonb_object_keys(v_effect)) NOT BETWEEN 3 AND 7';
  v_new:='(SELECT count(*) FROM jsonb_object_keys(v_effect)) NOT BETWEEN 3 AND 8';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_UNCANNY_DODGE_EFFECT_KEY_COUNT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_uncanny_dodge_effect_owner$;

-- S-02 weapon attacks are marked by the trusted roll/receipt path, never by browser data.
DO $patch_s02_weapon_attack_uncanny_dodge$
DECLARE
  v_definition text;
  v_old text:=E'  v_result:=public.gm_v5_apply_combat_effects_v1(\n';
  v_new text:=E'  IF v_hit AND NOT v_monk_flurry THEN\n'
    ||E'    v_effects:=jsonb_set(v_effects,''{0,attack_context}'',\n'
    ||E'      jsonb_build_object(''kind'',''weapon_attack'',''hit'',true,''receipt_id'',p_receipt_id),true);\n'
    ||E'  END IF;\n'
    ||v_old;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_S02_UNCANNY_DODGE_ATTACK_CONTEXT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_s02_weapon_attack_uncanny_dodge$;

-- Authenticated players can read and resolve only a reaction window targeting their own S-02 member.
CREATE OR REPLACE FUNCTION public.s02_get_pending_uncanny_dodge_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.uncanny_dodge_windows_2014%ROWTYPE;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.uncanny_dodge_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status='pending'
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  RETURN jsonb_build_object(
    'status','pending','window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),'Saldıran yaratık'),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'attack_kind',v_window.attack_kind
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_uncanny_dodge_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_uncanny_dodge_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_uncanny_dodge_2014(text,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.s02_resolve_uncanny_dodge_2014(
  p_code text,p_invite text,p_window_id uuid,p_decision text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.uncanny_dodge_windows_2014%ROWTYPE;
  v_rogue gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_damage_after integer;
  v_status text;
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
  v_request_id uuid:=gen_random_uuid();
  v_key text;
  v_digest text;
  v_old_role text;
  v_old_window_id text;
  v_attack_result jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('use','pass') THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window FROM gm_combat.uncanny_dodge_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','UNCANNY_DODGE_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','UNCANNY_DODGE_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_rogue FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_rogue.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','UNCANNY_DODGE_ROGUE_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_rogue.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('rogue','duzenbaz')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$'
     OR (v_binding.approved_sheet->>'level')::integer NOT BETWEEN 5 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','UNCANNY_DODGE_BINDING_INVALID');
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_rogue.conditions,'[]'::jsonb)) c(value)
     WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
       IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','UNCANNY_DODGE_INCAPACITATED');
  END IF;
  IF v_window.status<>'pending' THEN
    IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
      RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
    END IF;
    RETURN jsonb_build_object('status','conflict','error_code','UNCANNY_DODGE_WINDOW_ALREADY_RESOLVED');
  END IF;
  IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','UNCANNY_DODGE_ENCOUNTER_REVISION_CHANGED');
  END IF;

  IF p_decision='use' THEN
    SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
     WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
       AND actor_id=v_member::text FOR UPDATE;
    IF NOT FOUND OR NOT v_reaction.reaction_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','UNCANNY_DODGE_REACTION_UNAVAILABLE');
    END IF;
    v_damage_after:=floor(v_window.incoming_damage::numeric/2)::integer;
  ELSE
    v_damage_after:=v_window.incoming_damage;
  END IF;

  v_effect:=(v_window.source_effect-'attack_context')
    ||jsonb_build_object('amount',v_damage_after);
  v_effects:=jsonb_build_array(v_effect);
  v_key:='uncanny-dodge:'||p_window_id::text||':damage';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_window_id:=nullif(current_setting('gm_combat.uncanny_dodge_window_id',true),'');
  PERFORM set_config('gm_combat.uncanny_dodge_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.uncanny_dodge_window_id',coalesce(v_old_window_id,''),true);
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
    IF NOT FOUND THEN RAISE EXCEPTION 'UNCANNY_DODGE_REACTION_ATOMIC_SPEND_FAILED'; END IF;
  END IF;

  v_status:=CASE WHEN p_decision='use' THEN 'used' ELSE 'passed' END;
  v_result:=jsonb_build_object(
    'decision',p_decision,'incoming_damage',v_window.incoming_damage,
    'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
    'reaction_spent',p_decision='use','attack_kind',v_window.attack_kind,
    'combat_result',v_result,'resulting_revision',v_result->'resulting_revision'
  );

  IF v_window.source_kind='s02_attack' THEN
    SELECT result INTO v_attack_result FROM gm_s02.receipts
     WHERE id=v_window.attack_receipt_id AND room_id=v_room.id FOR UPDATE;
    UPDATE gm_s02.receipts
       SET v5_combat_applied_at=clock_timestamp(),
           v5_combat_operation_id=v_operation_id,
           v5_combat_apply_result=jsonb_build_object(
             'contract_version','GM_OWNER_RESULT_V1','status','committed',
             'receipt_id',v_window.attack_receipt_id,'attack_outcome','hit',
             'attack_result',v_attack_result,'combat_result',v_result->'combat_result',
             'uncanny_dodge',v_result,
             'resulting_revision',v_result->'resulting_revision',
             'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
               'action','query_operation','retry_after_ms',0)
           )
     WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
       AND v5_combat_operation_id IS NULL;
    IF NOT FOUND THEN RAISE EXCEPTION 'UNCANNY_DODGE_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
  END IF;

  UPDATE gm_combat.uncanny_dodge_windows_2014
     SET status=v_status,last_decision=p_decision,
         damage_after_reduction=v_damage_after,result=v_result,updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_uncanny_dodge_2014(text,text,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_uncanny_dodge_2014(text,text,uuid,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_uncanny_dodge_2014(text,text,uuid,text) TO authenticated;

COMMIT;
'\n'
    ||E'         OR (v_uncanny_effect->>''amount'')::integer<=0\n'
    ||E'         OR v_uncanny_effect->>''damage_type'' NOT IN (''acid'',''bludgeoning'',''cold'',''fire'',''force'',''lightning'',\n'
    ||E'           ''necrotic'',''piercing'',''poison'',''psychic'',''radiant'',''slashing'',''thunder'') THEN\n'
    ||E'        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n'
    ||E'          ''error_code'',''UNCANNY_DODGE_ATTACK_CONTEXT_INVALID'');\n'
    ||E'      END IF;\n'
    ||E'      SELECT * INTO v_uncanny_window FROM gm_combat.uncanny_dodge_windows_2014\n'
    ||E'       WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n'
    ||E'      IF FOUND THEN\n'
    ||E'        IF v_uncanny_window.source_effect IS DISTINCT FROM v_uncanny_effect\n'
    ||E'           OR v_uncanny_window.target_actor_id IS DISTINCT FROM v_uncanny_effect->>''target_actor_id'' THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n'
    ||E'            ''error_code'',''UNCANNY_DODGE_SOURCE_KEY_REUSED'');\n'
    ||E'        END IF;\n'
    ||E'        IF v_uncanny_window.status=''pending'' THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n'
    ||E'            ''feature_key'',''uncanny_dodge'',''window_id'',v_uncanny_window.window_id,\n'
    ||E'            ''target_actor_id'',v_uncanny_window.target_actor_id,\n'
    ||E'            ''damage_held'',v_uncanny_window.incoming_damage);\n'
    ||E'        END IF;\n'
    ||E'        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n'
    ||E'          ''feature_key'',''uncanny_dodge'',''window_id'',v_uncanny_window.window_id,\n'
    ||E'          ''stage'',v_uncanny_window.status,''result'',v_uncanny_window.result);\n'
    ||E'      END IF;\n'
    ||E'      SELECT * INTO v_uncanny_target FROM gm_combat.combatant_states\n'
    ||E'       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n'
    ||E'         AND actor_id=v_uncanny_effect->>''target_actor_id'' FOR UPDATE;\n'
    ||E'      SELECT * INTO v_uncanny_attacker FROM gm_combat.combatant_states\n'
    ||E'       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n'
    ||E'         AND actor_id=v_uncanny_effect->>''source_actor_id'' FOR SHARE;\n'
    ||E'      IF FOUND AND v_uncanny_target.actor_type=''player'' AND v_uncanny_target.hit_points>0\n'
    ||E'         AND translate(lower(coalesce(v_uncanny_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''rogue'',''duzenbaz'')\n'
    ||E'         AND coalesce(v_uncanny_target.sheet_snapshot->>''level'','''') ~ ''^[0-9]{1,2}$''\n'
    ||E'         AND (v_uncanny_target.sheet_snapshot->>''level'')::integer BETWEEN 5 AND 20\n'
    ||E'         AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_uncanny_target.conditions,''[]''::jsonb)) c(value)\n'
    ||E'           WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n'
    ||E'             IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned''))\n'
    ||E'         AND gm_scene.uncanny_dodge_attacker_visible_2014(p_room_id,p_encounter_id,\n'
    ||E'           v_uncanny_effect->>''source_actor_id'',v_uncanny_effect->>''target_actor_id'') THEN\n'
    ||E'        SELECT * INTO v_uncanny_reaction FROM gm_combat.combatant_reaction_states\n'
    ||E'         WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n'
    ||E'           AND actor_id=v_uncanny_target.actor_id FOR UPDATE;\n'
    ||E'        IF FOUND AND v_uncanny_reaction.reaction_available THEN\n'
    ||E'          v_uncanny_window_id:=gen_random_uuid();\n'
    ||E'          INSERT INTO gm_combat.uncanny_dodge_windows_2014(\n'
    ||E'            window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n'
    ||E'            attack_receipt_id,source_idempotency_key,source_effect,incoming_damage,\n'
    ||E'            damage_type,magical,attack_kind,expected_revision\n'
    ||E'          ) VALUES (v_uncanny_window_id,p_room_id,p_encounter_id,v_uncanny_target.actor_id,\n'
    ||E'            v_uncanny_attacker.actor_id,\n'
    ||E'            CASE WHEN coalesce(v_uncanny_effect #>> ''{attack_context,receipt_id}'','''') ~ ''^[0-9a-f-]{36}$'' THEN ''s02_attack'' ELSE ''gm_effect'' END,\n'
    ||E'            CASE WHEN coalesce(v_uncanny_effect #>> ''{attack_context,receipt_id}'','''') ~ ''^[0-9a-f-]{36}$''\n'
    ||E'              THEN (v_uncanny_effect #>> ''{attack_context,receipt_id}'')::uuid ELSE NULL END,\n'
    ||E'            p_idempotency_key,v_uncanny_effect,(v_uncanny_effect->>''amount'')::integer,\n'
    ||E'            lower(v_uncanny_effect->>''damage_type''),coalesce((v_uncanny_effect->>''magical'')::boolean,false),\n'
    ||E'            v_uncanny_effect #>> ''{attack_context,kind}'',p_expected_revision);\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n'
    ||E'            ''feature_key'',''uncanny_dodge'',''window_id'',v_uncanny_window_id,\n'
    ||E'            ''target_actor_id'',v_uncanny_target.actor_id,\n'
    ||E'            ''damage_held'',(v_uncanny_effect->>''amount'')::integer,\n'
    ||E'            ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n'
    ||E'              ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n'
    ||E'        END IF;\n'
    ||E'      END IF;\n'
    ||E'    END IF;\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_UNCANNY_DODGE_INTERCEPT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='(SELECT count(*) FROM jsonb_object_keys(v_effect)) NOT BETWEEN 3 AND 7';
  v_new:='(SELECT count(*) FROM jsonb_object_keys(v_effect)) NOT BETWEEN 3 AND 8';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_UNCANNY_DODGE_EFFECT_KEY_COUNT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_uncanny_dodge_effect_owner$;

-- S-02 weapon attacks are marked by the trusted roll/receipt path, never by browser data.
DO $patch_s02_weapon_attack_uncanny_dodge$
DECLARE
  v_definition text;
  v_old text:=E'  v_result:=public.gm_v5_apply_combat_effects_v1(\n';
  v_new text:=E'  IF v_hit AND NOT v_monk_flurry THEN\n'
    ||E'    v_effects:=jsonb_set(v_effects,''{0,attack_context}'',\n'
    ||E'      jsonb_build_object(''kind'',''weapon_attack'',''hit'',true,''receipt_id'',p_receipt_id),true);\n'
    ||E'  END IF;\n'
    ||v_old;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_S02_UNCANNY_DODGE_ATTACK_CONTEXT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_s02_weapon_attack_uncanny_dodge$;

-- Authenticated players can read and resolve only a reaction window targeting their own S-02 member.
CREATE OR REPLACE FUNCTION public.s02_get_pending_uncanny_dodge_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.uncanny_dodge_windows_2014%ROWTYPE;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.uncanny_dodge_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status='pending'
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  RETURN jsonb_build_object(
    'status','pending','window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),'Saldıran yaratık'),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'attack_kind',v_window.attack_kind
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_uncanny_dodge_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_uncanny_dodge_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_uncanny_dodge_2014(text,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.s02_resolve_uncanny_dodge_2014(
  p_code text,p_invite text,p_window_id uuid,p_decision text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.uncanny_dodge_windows_2014%ROWTYPE;
  v_rogue gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_damage_after integer;
  v_status text;
  v_operation_id uuid:=gen_random_uuid();
  v_command_id uuid:=gen_random_uuid();
  v_request_id uuid:=gen_random_uuid();
  v_key text;
  v_digest text;
  v_old_role text;
  v_old_window_id text;
  v_attack_result jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('use','pass') THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_UNCANNY_DODGE_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window FROM gm_combat.uncanny_dodge_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','UNCANNY_DODGE_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','UNCANNY_DODGE_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_rogue FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_rogue.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','UNCANNY_DODGE_ROGUE_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_rogue.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('rogue','duzenbaz')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$'
     OR (v_binding.approved_sheet->>'level')::integer NOT BETWEEN 5 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','UNCANNY_DODGE_BINDING_INVALID');
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_rogue.conditions,'[]'::jsonb)) c(value)
     WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
       IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
  ) THEN
    RETURN jsonb_build_object('status','rejected','error_code','UNCANNY_DODGE_INCAPACITATED');
  END IF;
  IF v_window.status<>'pending' THEN
    IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
      RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
    END IF;
    RETURN jsonb_build_object('status','conflict','error_code','UNCANNY_DODGE_WINDOW_ALREADY_RESOLVED');
  END IF;
  IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
    RETURN jsonb_build_object('status','conflict','error_code','UNCANNY_DODGE_ENCOUNTER_REVISION_CHANGED');
  END IF;

  IF p_decision='use' THEN
    SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
     WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
       AND actor_id=v_member::text FOR UPDATE;
    IF NOT FOUND OR NOT v_reaction.reaction_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','UNCANNY_DODGE_REACTION_UNAVAILABLE');
    END IF;
    v_damage_after:=floor(v_window.incoming_damage::numeric/2)::integer;
  ELSE
    v_damage_after:=v_window.incoming_damage;
  END IF;

  v_effect:=(v_window.source_effect-'attack_context')
    ||jsonb_build_object('amount',v_damage_after);
  v_effects:=jsonb_build_array(v_effect);
  v_key:='uncanny-dodge:'||p_window_id::text||':damage';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_window_id:=nullif(current_setting('gm_combat.uncanny_dodge_window_id',true),'');
  PERFORM set_config('gm_combat.uncanny_dodge_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.uncanny_dodge_window_id',coalesce(v_old_window_id,''),true);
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
    IF NOT FOUND THEN RAISE EXCEPTION 'UNCANNY_DODGE_REACTION_ATOMIC_SPEND_FAILED'; END IF;
  END IF;

  v_status:=CASE WHEN p_decision='use' THEN 'used' ELSE 'passed' END;
  v_result:=jsonb_build_object(
    'decision',p_decision,'incoming_damage',v_window.incoming_damage,
    'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
    'reaction_spent',p_decision='use','attack_kind',v_window.attack_kind,
    'combat_result',v_result,'resulting_revision',v_result->'resulting_revision'
  );

  IF v_window.source_kind='s02_attack' THEN
    SELECT result INTO v_attack_result FROM gm_s02.receipts
     WHERE id=v_window.attack_receipt_id AND room_id=v_room.id FOR UPDATE;
    UPDATE gm_s02.receipts
       SET v5_combat_applied_at=clock_timestamp(),
           v5_combat_operation_id=v_operation_id,
           v5_combat_apply_result=jsonb_build_object(
             'contract_version','GM_OWNER_RESULT_V1','status','committed',
             'receipt_id',v_window.attack_receipt_id,'attack_outcome','hit',
             'attack_result',v_attack_result,'combat_result',v_result->'combat_result',
             'uncanny_dodge',v_result,
             'resulting_revision',v_result->'resulting_revision',
             'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
               'action','query_operation','retry_after_ms',0)
           )
     WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
       AND v5_combat_operation_id IS NULL;
    IF NOT FOUND THEN RAISE EXCEPTION 'UNCANNY_DODGE_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
  END IF;

  UPDATE gm_combat.uncanny_dodge_windows_2014
     SET status=v_status,last_decision=p_decision,
         damage_after_reduction=v_damage_after,result=v_result,updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_uncanny_dodge_2014(text,text,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_uncanny_dodge_2014(text,text,uuid,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_uncanny_dodge_2014(text,text,uuid,text) TO authenticated;

COMMIT;
