-- D&D 5e 2014 Monk: Deflect Missiles.
-- A hit is held before HP changes, the defender owns the reaction decision,
-- and optional catch/return-throw is resolved atomically by the server.
BEGIN;

CREATE TABLE gm_combat.deflect_missile_windows_2014 (
  window_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL,
  encounter_id uuid NOT NULL,
  target_actor_id text NOT NULL,
  attacker_actor_id text NOT NULL,
  source_kind text NOT NULL CHECK (source_kind IN ('s02_attack','gm_effect')),
  attack_receipt_id uuid,
  source_idempotency_key text,
  source_effect jsonb,
  incoming_damage integer NOT NULL CHECK (incoming_damage BETWEEN 0 AND 99999),
  damage_type text NOT NULL CHECK (damage_type IN (
    'acid','bludgeoning','cold','fire','force','lightning',
    'necrotic','piercing','poison','psychic','radiant','slashing','thunder'
  )),
  magical boolean NOT NULL DEFAULT false,
  weapon_name text,
  missile_name text,
  missile_damage_formula text CHECK (
    missile_damage_formula IS NULL OR
    missile_damage_formula ~ '^(1|2|3|4|5|6|7|8|9|10)d(4|6|8|10|12|20)
  free_hand_available boolean NOT NULL DEFAULT false,
  expected_revision bigint NOT NULL CHECK (expected_revision >= 1),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','deflected','caught','passed','resolved','thrown')),
  reduction_roll integer CHECK (reduction_roll BETWEEN 0 AND 10),
  reduction_total integer CHECK (reduction_total >= 0),
  damage_after_reduction integer CHECK (damage_after_reduction BETWEEN 0 AND 99999),
  caught boolean NOT NULL DEFAULT false,
  last_decision text,
  result jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT deflect_missile_encounter_fk
    FOREIGN KEY (encounter_id)
    REFERENCES gm_combat.encounters(encounter_id) ON DELETE CASCADE
);

CREATE UNIQUE INDEX deflect_missile_receipt_unique_2014
  ON gm_combat.deflect_missile_windows_2014(attack_receipt_id)
  WHERE attack_receipt_id IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_effect_key_unique_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,source_idempotency_key)
  WHERE source_idempotency_key IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_one_open_window_2014
  ON gm_combat.deflect_missile_windows_2014(encounter_id)
  WHERE status IN ('pending','deflected','caught');
CREATE INDEX deflect_missile_target_pending_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,target_actor_id,status,created_at DESC);

ALTER TABLE gm_combat.deflect_missile_windows_2014 OWNER TO postgres;
ALTER TABLE gm_combat.deflect_missile_windows_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.deflect_missile_windows_2014 FROM PUBLIC,anon,authenticated,service_role;
COMMENT ON TABLE gm_combat.deflect_missile_windows_2014 IS
  'Server-owned D&D 5e 2014 Deflect Missiles reaction window. Damage is held until the target Monk resolves the reaction.';

-- Extend the generic V5 damage-owner path for explicitly identified GM/NPC ranged-weapon hits.
-- Existing untagged damage remains unchanged; generic damage is never guessed to be an attack.
DO $patch_combat_effects$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
  );

  v_old:='  v_now timestamptz := clock_timestamp();';
  v_new:=v_old||E'\n  v_deflect_effect jsonb;\n  v_deflect_target gm_combat.combatant_states%ROWTYPE;\n  v_deflect_reaction gm_combat.combatant_reaction_states%ROWTYPE;\n  v_deflect_window gm_combat.deflect_missile_windows_2014%ROWTYPE;\n  v_deflect_level integer;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_window_id uuid;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT EXISTS (SELECT 1 FROM gm_combat.combatant_states WHERE encounter_id=p_encounter_id) THEN\n    RAISE EXCEPTION ''V5_COMBATANT_STATE_NOT_SEEDED'';\n  END IF;';
  v_new:=E'  SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n   WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n     AND status IN (''pending'',''deflected'',''caught'') FOR UPDATE;\n  IF FOUND AND current_setting(''gm_combat.deflect_window_id'',true) IS DISTINCT FROM v_deflect_window.window_id::text\n     AND v_deflect_window.source_idempotency_key IS DISTINCT FROM p_idempotency_key THEN\n    RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n      ''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'',''window_id'',v_deflect_window.window_id);\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PENDING_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- GM ranged-reaction source-key replay must happen before the encounter
  -- revision guard because resolving the defender's reaction advances it.
  v_old:=E'  SELECT * INTO v_encounter FROM gm_combat.encounters\n   WHERE encounter_id=p_encounter_id AND room_id=p_room_id\n   FOR UPDATE;';
  v_new:=E'  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n'
    ||E'    SELECT value INTO v_deflect_effect FROM jsonb_array_elements(p_effects)\n'
    ||E'     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon'' LIMIT 1;\n'
    ||E'    IF v_deflect_effect IS NOT NULL THEN\n'
    ||E'      SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n'
    ||E'       WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n'
    ||E'      IF FOUND THEN\n'
    ||E'        IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n'
    ||E'           OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n'
    ||E'            ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n'
    ||E'        END IF;\n'
    ||E'        IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n'
    ||E'            ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'            ''target_actor_id'',v_deflect_window.target_actor_id,\n'
    ||E'            ''damage_held'',v_deflect_window.incoming_damage,''stage'',v_deflect_window.status);\n'
    ||E'        END IF;\n'
    ||E'        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n'
    ||E'          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'          ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n'
    ||E'      END IF;\n'
    ||E'    END IF;\n'
    ||E'  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_GM_REPLAY_EARLY_LOOKUP_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  FOR v_effect IN SELECT value FROM jsonb_array_elements(p_effects)\n  LOOP';
  v_new:=E'  -- A GM/NPC ranged-weapon hit must be tagged explicitly by the attack resolver.\n  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n    SELECT value INTO v_deflect_effect\n      FROM jsonb_array_elements(p_effects)\n     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon''\n     LIMIT 1;\n  END IF;\n  IF v_deflect_effect IS NOT NULL THEN\n    SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n     WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n    IF FOUND THEN\n      IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n         OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n          ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n      END IF;\n      IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n          ''target_actor_id'',v_deflect_window.target_actor_id,\n          ''damage_held'',v_deflect_window.incoming_damage,\n          ''stage'',v_deflect_window.status);\n      END IF;\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n        ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n        ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n    END IF;\n    IF jsonb_array_length(p_effects)<>1\n       OR coalesce(v_deflect_effect #>> ''{missile_context,missile_name}'','''')=''''\n       OR (coalesce((v_deflect_effect #>> ''{missile_context,missile_catchable}'')::boolean,false)\n         AND coalesce(v_deflect_effect #>> ''{missile_context,damage_dice_formula}'','''') !~ ''^(1|2|3|4|5|6|7|8|9|10)d(4|6|8|10|12|20)\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n        ''error_code'',''DEFLECT_MISSILES_ATTACK_CONTEXT_INVALID'');\n    END IF;\n    SELECT * INTO v_deflect_target FROM gm_combat.combatant_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_deflect_effect->>''target_actor_id'' FOR UPDATE;\n    IF FOUND AND v_deflect_target.actor_type=''player''\n       AND translate(lower(coalesce(v_deflect_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n       AND coalesce(v_deflect_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n       AND (v_deflect_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n       AND v_deflect_target.hit_points>0\n       AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_deflect_target.conditions,''[]''::jsonb)) c(value)\n         WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n           IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n      SELECT * INTO v_deflect_reaction FROM gm_combat.combatant_reaction_states\n       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n         AND actor_id=v_deflect_target.actor_id FOR UPDATE;\n      IF FOUND AND v_deflect_reaction.reaction_available THEN\n        v_deflect_catchable:=coalesce((v_deflect_effect #>> ''{missile_context,missile_catchable}'')::boolean,false);\n        IF jsonb_typeof(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n          SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n            INTO v_deflect_hands_used,v_deflect_two_handed\n            FROM jsonb_array_elements(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n        END IF;\n        v_deflect_window_id:=gen_random_uuid();\n        INSERT INTO gm_combat.deflect_missile_windows_2014(\n          window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n          source_idempotency_key,source_effect,incoming_damage,damage_type,magical,\n          weapon_name,missile_name,missile_damage_formula,catchable,free_hand_available,expected_revision\n        ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_deflect_target.actor_id,\n          coalesce(v_deflect_effect->>''source_actor_id'',''gm:''||p_gm_user_id::text),''gm_effect'',\n          p_idempotency_key,v_deflect_effect,(v_deflect_effect->>''amount'')::integer,\n          lower(v_deflect_effect->>''damage_type''),coalesce((v_deflect_effect #>> ''{missile_context,magical}'')::boolean,false),\n          nullif(v_deflect_effect #>> ''{missile_context,weapon_name}'',''''),v_deflect_effect #>> ''{missile_context,missile_name}'',\n          nullif(v_deflect_effect #>> ''{missile_context,damage_dice_formula}'',''''),\n          v_deflect_catchable,(v_deflect_hands_used<2 AND NOT v_deflect_two_handed),p_expected_revision);\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window_id,\n          ''target_actor_id'',v_deflect_target.actor_id,\n          ''damage_held'',(v_deflect_effect->>''amount'')::integer,\n          ''missile_name'',v_deflect_effect #>> ''{missile_context,missile_name}'',\n          ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n            ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n      END IF;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PREFLIGHT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_combat_effects$;

-- Extend and patch the player S-02 weapon receipt owner without replacing newer
-- Extra Attack, Flurry, Sneak Attack, ammunition, and resource synchronization logic.
DO $patch_s02_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );

  v_old:='  v_new_ki_state jsonb;';
  v_new:=v_old||E'\n  v_deflect_triggered boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_free_hand boolean:=false;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_reaction_available boolean:=false;\n  v_deflect_monk_level integer:=0;\n  v_deflect_window_id uuid;\n  v_deflect_revision bigint;\n  v_deflect_pending jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT FOUND OR v_encounter.status<>''active''\n     OR v_encounter.created_by IS NULL THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_S02_ATTACK_ENCOUNTER_NOT_ACTIVE'');\n  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (SELECT 1 FROM gm_combat.deflect_missile_windows_2014 w\n      WHERE w.room_id=p_room_id AND w.encounter_id=p_encounter_id\n        AND w.status IN (''pending'',''deflected'',''caught'')\n        AND w.attack_receipt_id IS DISTINCT FROM p_receipt_id) THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'');\n  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF coalesce((v_attack->>''sneak_attack_applied'')::boolean,false) THEN';
  v_new:=E'  -- S-02 receipts contain only weapon attacks. A positive normal range therefore\n  -- identifies a ranged weapon attack (including a thrown weapon), not a spell attack.\n  IF v_hit AND NOT v_monk_flurry\n     AND coalesce(v_attack->>''range_normal_ft'','''') ~ ''^[1-9][0-9]*$''\n     AND v_target.actor_type=''player''\n     AND translate(lower(coalesce(v_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n     AND coalesce(v_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n     AND (v_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n     AND v_target.hit_points>0\n     AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n       WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n         IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n    SELECT reaction_available INTO v_deflect_reaction_available\n      FROM gm_combat.combatant_reaction_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_target.actor_id FOR UPDATE;\n    IF coalesce(v_deflect_reaction_available,false) THEN\n      v_deflect_monk_level:=(v_target.sheet_snapshot->>''level'')::integer;\n      v_deflect_catchable:=\n        (coalesce((v_attack->>''ammunition_required'')::boolean,false)\n          AND nullif(v_attack->>''ammunition_name'','''') IS NOT NULL)\n        OR coalesce((v_attack->>''thrown_attack'')::boolean,false)\n        OR lower(coalesce(v_attack->>''weapon_name'','''')) IN\n          (''dagger'',''hançer'',''handaxe'',''el baltası'',''light hammer'',''hafif çekiç'',\n           ''dart'',''ok'',''arrow'',''javelin'',''mızrak'',''spear'',''trident'',''üç dişli mızrak'',''net'',''ağ'');\n      IF v_deflect_catchable AND coalesce(v_attack->>''damage_dice_formula'','''') !~ ''^(1|2|3|4|5|6|7|8|9|10)d(4|6|8|10|12|20)\n        SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n          INTO v_deflect_hands_used,v_deflect_two_handed\n          FROM jsonb_array_elements(v_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n      END IF;\n      v_deflect_free_hand:=(v_deflect_hands_used<2 AND NOT v_deflect_two_handed);\n      v_deflect_triggered:=true;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_TRIGGER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,';
  v_new:='    ''amount'',CASE WHEN v_hit AND NOT v_deflect_triggered THEN v_damage ELSE 0 END,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_HOLD_DAMAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  UPDATE gm_s02.receipts\n     SET v5_combat_applied_at=clock_timestamp(),\n         v5_combat_operation_id=p_operation_id,\n         v5_combat_apply_result=v_result\n   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;';
  v_new:=E'  IF v_deflect_triggered THEN\n    SELECT revision INTO v_deflect_revision FROM gm_combat.encounters\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;\n    v_deflect_window_id:=gen_random_uuid();\n    INSERT INTO gm_combat.deflect_missile_windows_2014(\n      window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n      attack_receipt_id,incoming_damage,damage_type,magical,weapon_name,missile_name,missile_damage_formula,\n      catchable,free_hand_available,expected_revision\n    ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_target.actor_id,p_member_id::text,\n      ''s02_attack'',p_receipt_id,v_damage,v_damage_type,v_magical,\n      coalesce(v_attack->>''weapon_name'',''Menzilli silah''),\n      coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      v_attack->>''damage_dice_formula'',v_deflect_catchable,v_deflect_free_hand,v_deflect_revision);\n    v_deflect_pending:=jsonb_build_object(\n      ''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n      ''receipt_id'',p_receipt_id,''window_id'',v_deflect_window_id,\n      ''attack_outcome'',''hit'',''attack_result'',v_attack,\n      ''damage_held'',v_damage,''target_actor_id'',v_target.actor_id,\n      ''target_name'',v_target.display_name,\n      ''missile_name'',coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n        ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n    UPDATE gm_s02.receipts\n       SET v5_combat_applied_at=clock_timestamp(),\n           v5_combat_operation_id=p_operation_id,\n           v5_combat_apply_result=v_deflect_pending\n     WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;\n    RETURN v_deflect_pending;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_attack$;

CREATE OR REPLACE FUNCTION public.s02_get_pending_deflect_missiles_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_targets jsonb:='[]'::jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status IN ('pending','deflected','caught')
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',actor_id,'name',display_name,'actor_type',actor_type,
      'armor_class',armor_class
    ) ORDER BY display_name),'[]'::jsonb)
    INTO v_targets
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id<>v_member::text AND hit_points>0;
  RETURN jsonb_build_object(
    'status',v_window.status,'window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),
      CASE WHEN v_window.attacker_actor_id LIKE 'gm:%' THEN 'Oyun Yöneticisi'
           ELSE 'Saldıran yaratık' END),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'weapon_name',v_window.weapon_name,'missile_name',v_window.missile_name,
    'missile_damage_formula',v_window.missile_damage_formula,
    'catchable',v_window.catchable AND v_window.free_hand_available,
    'free_hand_available',v_window.free_hand_available,
    'reduction_roll',v_window.reduction_roll,'reduction_total',v_window.reduction_total,
    'damage_after_reduction',v_window.damage_after_reduction,
    'caught',v_window.caught,'result',v_window.result,
    'throw_targets',v_targets
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) TO authenticated;


CREATE OR REPLACE FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_attacker_size integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_attacker_token_count integer;
  v_hostile record;
  v_hostile_size integer;
  v_gap_x integer;
  v_gap_y integer;
BEGIN
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;
  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  IF NOT FOUND OR v_attacker.hit_points<=0 OR v_attacker.actor_type<>'player' THEN
    RETURN false;
  END IF;
  SELECT count(*),min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_attacker_token_count,v_attacker_x,v_attacker_y,v_attacker_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_attacker_actor_id;
  IF v_attacker_token_count<>1 OR v_attacker_x IS NULL OR v_attacker_y IS NULL
     OR lower(coalesce(v_attacker_token->>'kind',''))<>'pc' THEN
    RETURN false;
  END IF;
  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_attacker.sheet_snapshot);
  IF v_attacker_size IS NULL THEN RETURN false; END IF;

  FOR v_hostile IN
    SELECT c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot,
           count(*) token_count,
           min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END) token_x,
           min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END) token_y,
           min(lower(coalesce(e.value->>'kind',''))) token_kind
      FROM gm_combat.combatant_states c
      JOIN LATERAL jsonb_array_elements(v_scene.scene_json->'entities') e(value)
        ON e.value->>'actorId'=c.actor_id
     WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
       AND c.actor_id<>p_attacker_actor_id AND c.hit_points>0
       AND lower(coalesce(e.value->>'kind','')) IN ('enemy','ally','pc')
       AND c.actor_type IN ('player','npc')
     GROUP BY c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot
  LOOP
    IF v_hostile.token_count<>1 OR v_hostile.token_x IS NULL OR v_hostile.token_y IS NULL
       OR (v_hostile.actor_type='player' AND v_hostile.token_kind<>'pc')
       OR (v_hostile.actor_type='npc' AND v_hostile.token_kind='pc')
       OR v_hostile.token_kind<>'enemy' THEN
      CONTINUE;
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_hostile.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) THEN
      CONTINUE;
    END IF;
    v_hostile_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_hostile.actor_type,v_hostile.sheet_snapshot
    );
    IF v_hostile_size IS NULL THEN CONTINUE; END IF;
    v_gap_x:=greatest(0,v_attacker_x-(v_hostile.token_x+v_hostile_size-1),
      v_hostile.token_x-(v_attacker_x+v_attacker_size-1));
    v_gap_y:=greatest(0,v_attacker_y-(v_hostile.token_y+v_hostile_size-1),
      v_hostile.token_y-(v_attacker_y+v_attacker_size-1));
    IF greatest(v_gap_x,v_gap_y)*5<=5
       AND gm_scene.combatant_can_see_actor_2014(
         p_room_id,p_encounter_id,v_hostile.actor_id,p_attacker_actor_id
       ) THEN
      RETURN true;
    END IF;
  END LOOP;
  RETURN false;
END;
$fn$;
ALTER FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_resolve_deflect_missiles_2014(
  p_code text,
  p_invite text,
  p_window_id uuid,
  p_decision text,
  p_throw_target_actor_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_monk gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_character jsonb;
  v_new_ki_state jsonb;
  v_ki_remaining integer;
  v_level integer;
  v_dex integer;
  v_dex_mod integer;
  v_prof integer;
  v_reduction_roll integer;
  v_reduction integer;
  v_damage_after integer;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_status text;
  v_old_role text;
  v_old_deflect_window_id text;
  v_command_id uuid;
  v_operation_id uuid;
  v_request_id uuid;
  v_key text;
  v_digest text;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_count integer;
  v_to_count integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_from_size integer;
  v_to_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_cover jsonb;
  v_target_ac integer;
  v_disadvantage boolean:=false;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_dice_sides integer;
  v_dice_count integer;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_sum integer:=0;
  v_attack_bonus integer;
  v_attack_total integer;
  v_hit boolean:=false;
  v_critical boolean:=false;
  v_i integer;
  v_damage integer:=0;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('deflect','pass','catch','drop','throw') THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','DEFLECT_MISSILES_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_monk FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_monk.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_MONK_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_monk.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[3-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_PLAYER_BINDING_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 3 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_LEVEL_INVALID');
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_monk.conditions,'[]'::jsonb)) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
      IN ('incapacitated','unconscious','paralyzed','petrified','stunned')) THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_INCAPACITATED');
  END IF;

  IF p_decision IN ('deflect','pass') THEN
    IF v_window.status<>'pending' THEN
      IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
        RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
      END IF;
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_WINDOW_ALREADY_RESOLVED');
    END IF;
    IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_REVISION_CHANGED');
    END IF;
    IF p_decision='deflect' THEN
      SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text FOR UPDATE;
      IF NOT FOUND OR NOT v_reaction.reaction_available THEN
        RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_REACTION_UNAVAILABLE');
      END IF;
      v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
        nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
      v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
      v_reduction_roll:=1+floor(random()*10)::integer;
      v_reduction:=greatest(0,v_reduction_roll+v_dex_mod+v_level);
      v_damage_after:=greatest(0,v_window.incoming_damage-v_reduction);
    ELSE
      v_reduction_roll:=0;v_reduction:=0;v_damage_after:=v_window.incoming_damage;
    END IF;

    IF v_window.source_kind='s02_attack' THEN
      v_effect:=jsonb_build_object(
        'type','damage','target_actor_id',v_window.target_actor_id,
        'source_actor_id',v_window.attacker_actor_id,
        'amount',v_damage_after,'damage_type',v_window.damage_type,
        'magical',v_window.magical
      );
    ELSE
      v_effect:=(coalesce(v_window.source_effect,'{}'::jsonb) - 'missile_context')
        ||jsonb_build_object(
          'amount',v_damage_after,
          'magical',coalesce((v_window.source_effect #>> '{missile_context,magical}')::boolean,false)
        );
    END IF;
    v_effects:=jsonb_build_array(v_effect);
    v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
    v_key:='deflect-missiles:'||p_window_id::text||':damage';
    v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
    v_old_role:=current_setting('request.jwt.claim.role',true);
    PERFORM set_config('request.jwt.claim.role','service_role',true);
    v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
    PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
    v_result:=public.gm_v5_apply_combat_effects_v1(
      v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
      v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
      v_key,v_digest,v_effects
    );
    PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
    PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
    IF v_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_result;
    END IF;
    IF p_decision='deflect' THEN
      UPDATE gm_combat.combatant_reaction_states
         SET reaction_available=false,last_spent_at=clock_timestamp(),
             revision=revision+1,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text AND reaction_available=true;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_REACTION_ATOMIC_SPEND_FAILED'; END IF;
    END IF;

    v_status:=CASE WHEN p_decision='pass' THEN 'passed'
      WHEN v_damage_after=0 AND v_window.catchable AND v_window.free_hand_available THEN 'deflected'
      ELSE 'resolved' END;
    v_result:=jsonb_build_object(
      'decision',p_decision,'reduction_roll',v_reduction_roll,
      'reduction_total',v_reduction,'incoming_damage',v_window.incoming_damage,
      'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
      'reaction_spent',p_decision='deflect',
      'catch_available',v_status='deflected',
      'missile_name',v_window.missile_name,
      'combat_result',v_result,
      'resulting_revision',v_result->'resulting_revision'
    );
    IF v_window.source_kind='s02_attack' THEN
      UPDATE gm_s02.receipts
         SET v5_combat_apply_result=jsonb_build_object(
           'contract_version','GM_OWNER_RESULT_V1','status','committed',
           'receipt_id',v_window.attack_receipt_id,
           'original_operation_id',v5_combat_operation_id,
           'attack_outcome','hit','attack_result',result,
           'combat_result',v_result->'combat_result',
           'deflect_missiles',v_result,
           'resulting_revision',v_result->'resulting_revision',
           'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
             'action','query_operation','retry_after_ms',0)
         )
       WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
         AND v5_combat_operation_id IS NOT NULL;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status=v_status,last_decision=p_decision,
           reduction_roll=v_reduction_roll,reduction_total=v_reduction,
           damage_after_reduction=v_damage_after,result=v_result,
           expected_revision=coalesce((v_result->>'resulting_revision')::bigint,v_encounter.revision),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
  END IF;

  IF p_decision IN ('catch','drop') THEN
    IF v_window.status<>'deflected' OR v_window.damage_after_reduction<>0
       OR NOT v_window.catchable OR NOT v_window.free_hand_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_CATCH_NOT_AVAILABLE');
    END IF;
    IF p_decision='catch' THEN
      UPDATE gm_combat.deflect_missile_windows_2014
         SET status='caught',caught=true,last_decision='catch',
             result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',true),
             updated_at=clock_timestamp()
       WHERE window_id=p_window_id;
      RETURN jsonb_build_object('status','caught','window_id',p_window_id,
        'missile_name',v_window.missile_name);
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status='resolved',last_decision='drop',
           result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',false),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status','resolved','window_id',p_window_id,'caught',false);
  END IF;

  -- The caught missile may be thrown as part of the same reaction. Range,
  -- target AC, cover, DEX/proficiency, attack roll, Ki and damage are server-owned.
  IF v_window.status<>'caught' OR NOT v_window.caught
     OR nullif(btrim(coalesce(p_throw_target_actor_id,'')),'') IS NULL
     OR p_throw_target_actor_id=v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_NOT_AVAILABLE');
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=p_throw_target_actor_id FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TARGET_INVALID');
  END IF;
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_window.encounter_id::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_GRID_REQUIRED');
  END IF;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_from_count,v_from_x,v_from_y,v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_to_count,v_to_x,v_to_y,v_to_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_throw_target_actor_id;
  IF coalesce(v_from_count,0)<>1 OR coalesce(v_to_count,0)<>1
     OR v_from_x IS NULL OR v_from_y IS NULL OR v_to_x IS NULL OR v_to_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_NOT_MAPPED');
  END IF;
  IF (v_monk.actor_type='player' AND lower(coalesce(v_from_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='player' AND lower(coalesce(v_to_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='npc' AND lower(coalesce(v_to_token->>'kind',''))='pc') THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_KIND_INVALID');
  END IF;
  v_from_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_monk.sheet_snapshot);
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_ACTOR_SIZE_UNKNOWN');
  END IF;
  v_gap_x:=greatest(0,v_from_x-(v_to_x+v_to_size-1),v_to_x-(v_from_x+v_from_size-1));
  v_gap_y:=greatest(0,v_from_y-(v_to_y+v_to_size-1),v_to_y-(v_from_y+v_from_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_OUT_OF_RANGE',
      'distance_ft',v_distance_ft,'normal_range_ft',20,'long_range_ft',60);
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room.id,v_window.encounter_id,v_member::text,p_throw_target_actor_id
  );
  IF v_cover->>'cover_level'='total' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOTAL_COVER');
  END IF;
  v_disadvantage:=v_distance_ft>20 OR gm_scene.dodge_attack_disadvantage_2014(
    v_room.id,v_window.encounter_id,p_throw_target_actor_id,v_member::text
  ) OR gm_scene.ranged_attack_close_hostile_disadvantage_2014(
    v_room.id,v_window.encounter_id,v_member::text
  );
  v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
    nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
  v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
  v_prof:=2+floor((v_level-1)::numeric/4)::integer;
  v_attack_bonus:=v_dex_mod+v_prof;
  v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_disadvantage THEN 1+floor(random()*20)::integer ELSE NULL END;
  v_natural:=CASE WHEN v_natural_b IS NULL THEN v_natural_a ELSE least(v_natural_a,v_natural_b) END;
  v_attack_total:=v_natural+v_dex_mod+v_prof;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  IF coalesce(v_window.missile_damage_formula,'') !~ '^(1|2|3|4|5|6|7|8|9|10)d(4|6|8|10|12|20)
  IF v_hit THEN
    FOR v_i IN 1..v_dice_count LOOP
      v_reduction_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_reduction_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_reduction_roll);
    END LOOP;
    v_damage:=greatest(0,v_damage_sum+v_dex_mod);
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_NO_KI');
  END IF;
  v_ki_remaining:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_CHARACTER_MISSING'; END IF;
  v_new_ki_state:=jsonb_build_object('max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_SYNC_FAILED'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
      coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_APPROVED_SHEET_SYNC_FAILED'; END IF;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
      coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
      jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
        'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','damage','target_actor_id',p_throw_target_actor_id,
    'source_actor_id',v_member::text,'amount',v_damage,
    'damage_type',v_window.damage_type,'magical',v_window.magical
  ));
  v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
  v_key:='deflect-missiles:'||p_window_id::text||':throw';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||p_throw_target_actor_id,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
  PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBAT_APPLY_FAILED: %',v_result->>'error_code';
  END IF;
  v_result:=jsonb_build_object(
    'missile_name',v_window.missile_name,'target_actor_id',p_throw_target_actor_id,
    'attack_d20',CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END,
    'attack_total',v_attack_total,'attack_bonus',v_dex_mod+v_prof,
    'target_ac',v_target_ac,'distance_ft',v_distance_ft,
    'normal_range_ft',20,'long_range_ft',60,
    'disadvantage',v_disadvantage,'critical',v_critical,'hit',v_hit,
    'missile_damage_formula',v_window.missile_damage_formula,
    'damage_dice_sides',v_dice_sides,'damage_dice',v_damage_dice,
    'damage',v_damage,'damage_type',v_window.damage_type,
    'ki_spent',1,'ki_remaining',v_ki_remaining,
    'combat_result',v_result
  );
  UPDATE gm_combat.deflect_missile_windows_2014
     SET status='thrown',last_decision='throw',result=coalesce(result,'{}'::jsonb)||jsonb_build_object('throw_result',v_result),
         updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status','thrown','window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) TO authenticated;

DO $patch_deflect_idempotency$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)'::regprocedure
  );
  v_old:=E'  IF p_decision IN (''deflect'',''pass'') THEN';
  v_new:=E'  IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL AND (\n'
    ||E'       (p_decision=''deflect'' AND v_window.status IN (''deflected'',''resolved''))\n'
    ||E'       OR (p_decision=''pass'' AND v_window.status=''passed'')\n'
    ||E'       OR (p_decision=''catch'' AND v_window.status=''caught'')\n'
    ||E'       OR (p_decision=''drop'' AND v_window.status=''resolved'')\n'
    ||E'       OR (p_decision=''throw'' AND v_window.status=''thrown'')) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''duplicate'',''window_id'',p_window_id,\n'
    ||E'      ''stage'',v_window.status,''result'',v_window.result);\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_IDEMPOTENCY_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_deflect_idempotency$;

NOTIFY pgrst,'reload schema';
COMMIT;

  ),
  catchable boolean NOT NULL DEFAULT false,
  free_hand_available boolean NOT NULL DEFAULT false,
  expected_revision bigint NOT NULL CHECK (expected_revision >= 1),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','deflected','caught','passed','resolved','thrown')),
  reduction_roll integer CHECK (reduction_roll BETWEEN 0 AND 10),
  reduction_total integer CHECK (reduction_total >= 0),
  damage_after_reduction integer CHECK (damage_after_reduction BETWEEN 0 AND 99999),
  caught boolean NOT NULL DEFAULT false,
  last_decision text,
  result jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT deflect_missile_encounter_fk
    FOREIGN KEY (encounter_id)
    REFERENCES gm_combat.encounters(encounter_id) ON DELETE CASCADE
);

CREATE UNIQUE INDEX deflect_missile_receipt_unique_2014
  ON gm_combat.deflect_missile_windows_2014(attack_receipt_id)
  WHERE attack_receipt_id IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_effect_key_unique_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,source_idempotency_key)
  WHERE source_idempotency_key IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_one_open_window_2014
  ON gm_combat.deflect_missile_windows_2014(encounter_id)
  WHERE status IN ('pending','deflected','caught');
CREATE INDEX deflect_missile_target_pending_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,target_actor_id,status,created_at DESC);

ALTER TABLE gm_combat.deflect_missile_windows_2014 OWNER TO postgres;
ALTER TABLE gm_combat.deflect_missile_windows_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.deflect_missile_windows_2014 FROM PUBLIC,anon,authenticated,service_role;
COMMENT ON TABLE gm_combat.deflect_missile_windows_2014 IS
  'Server-owned D&D 5e 2014 Deflect Missiles reaction window. Damage is held until the target Monk resolves the reaction.';

-- Extend the generic V5 damage-owner path for explicitly identified GM/NPC ranged-weapon hits.
-- Existing untagged damage remains unchanged; generic damage is never guessed to be an attack.
DO $patch_combat_effects$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
  );

  v_old:='  v_now timestamptz := clock_timestamp();';
  v_new:=v_old||E'\n  v_deflect_effect jsonb;\n  v_deflect_target gm_combat.combatant_states%ROWTYPE;\n  v_deflect_reaction gm_combat.combatant_reaction_states%ROWTYPE;\n  v_deflect_window gm_combat.deflect_missile_windows_2014%ROWTYPE;\n  v_deflect_level integer;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_window_id uuid;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT EXISTS (SELECT 1 FROM gm_combat.combatant_states WHERE encounter_id=p_encounter_id) THEN\n    RAISE EXCEPTION ''V5_COMBATANT_STATE_NOT_SEEDED'';\n  END IF;';
  v_new:=E'  SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n   WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n     AND status IN (''pending'',''deflected'',''caught'') FOR UPDATE;\n  IF FOUND AND current_setting(''gm_combat.deflect_window_id'',true) IS DISTINCT FROM v_deflect_window.window_id::text\n     AND v_deflect_window.source_idempotency_key IS DISTINCT FROM p_idempotency_key THEN\n    RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n      ''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'',''window_id'',v_deflect_window.window_id);\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PENDING_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- GM ranged-reaction source-key replay must happen before the encounter
  -- revision guard because resolving the defender's reaction advances it.
  v_old:=E'  SELECT * INTO v_encounter FROM gm_combat.encounters\n   WHERE encounter_id=p_encounter_id AND room_id=p_room_id\n   FOR UPDATE;';
  v_new:=E'  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n'
    ||E'    SELECT value INTO v_deflect_effect FROM jsonb_array_elements(p_effects)\n'
    ||E'     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon'' LIMIT 1;\n'
    ||E'    IF v_deflect_effect IS NOT NULL THEN\n'
    ||E'      SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n'
    ||E'       WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n'
    ||E'      IF FOUND THEN\n'
    ||E'        IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n'
    ||E'           OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n'
    ||E'            ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n'
    ||E'        END IF;\n'
    ||E'        IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n'
    ||E'            ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'            ''target_actor_id'',v_deflect_window.target_actor_id,\n'
    ||E'            ''damage_held'',v_deflect_window.incoming_damage,''stage'',v_deflect_window.status);\n'
    ||E'        END IF;\n'
    ||E'        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n'
    ||E'          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'          ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n'
    ||E'      END IF;\n'
    ||E'    END IF;\n'
    ||E'  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_GM_REPLAY_EARLY_LOOKUP_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  FOR v_effect IN SELECT value FROM jsonb_array_elements(p_effects)\n  LOOP';
  v_new:=E'  -- A GM/NPC ranged-weapon hit must be tagged explicitly by the attack resolver.\n  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n    SELECT value INTO v_deflect_effect\n      FROM jsonb_array_elements(p_effects)\n     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon''\n     LIMIT 1;\n  END IF;\n  IF v_deflect_effect IS NOT NULL THEN\n    SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n     WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n    IF FOUND THEN\n      IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n         OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n          ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n      END IF;\n      IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n          ''target_actor_id'',v_deflect_window.target_actor_id,\n          ''damage_held'',v_deflect_window.incoming_damage,\n          ''stage'',v_deflect_window.status);\n      END IF;\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n        ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n        ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n    END IF;\n    IF jsonb_array_length(p_effects)<>1\n       OR coalesce(v_deflect_effect #>> ''{missile_context,missile_name}'','''')='''' THEN\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n        ''error_code'',''DEFLECT_MISSILES_ATTACK_CONTEXT_INVALID'');\n    END IF;\n    SELECT * INTO v_deflect_target FROM gm_combat.combatant_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_deflect_effect->>''target_actor_id'' FOR UPDATE;\n    IF FOUND AND v_deflect_target.actor_type=''player''\n       AND translate(lower(coalesce(v_deflect_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n       AND coalesce(v_deflect_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n       AND (v_deflect_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n       AND v_deflect_target.hit_points>0\n       AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_deflect_target.conditions,''[]''::jsonb)) c(value)\n         WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n           IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n      SELECT * INTO v_deflect_reaction FROM gm_combat.combatant_reaction_states\n       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n         AND actor_id=v_deflect_target.actor_id FOR UPDATE;\n      IF FOUND AND v_deflect_reaction.reaction_available THEN\n        v_deflect_catchable:=coalesce((v_deflect_effect #>> ''{missile_context,missile_catchable}'')::boolean,false);\n        IF jsonb_typeof(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n          SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n            INTO v_deflect_hands_used,v_deflect_two_handed\n            FROM jsonb_array_elements(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n        END IF;\n        v_deflect_window_id:=gen_random_uuid();\n        INSERT INTO gm_combat.deflect_missile_windows_2014(\n          window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n          source_idempotency_key,source_effect,incoming_damage,damage_type,magical,\n          weapon_name,missile_name,catchable,free_hand_available,expected_revision\n        ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_deflect_target.actor_id,\n          coalesce(v_deflect_effect->>''source_actor_id'',''gm:''||p_gm_user_id::text),''gm_effect'',\n          p_idempotency_key,v_deflect_effect,(v_deflect_effect->>''amount'')::integer,\n          lower(v_deflect_effect->>''damage_type''),coalesce((v_deflect_effect #>> ''{missile_context,magical}'')::boolean,false),\n          nullif(v_deflect_effect #>> ''{missile_context,weapon_name}'',''''),v_deflect_effect #>> ''{missile_context,missile_name}'',\n          v_deflect_catchable,(v_deflect_hands_used<2 AND NOT v_deflect_two_handed),p_expected_revision);\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window_id,\n          ''target_actor_id'',v_deflect_target.actor_id,\n          ''damage_held'',(v_deflect_effect->>''amount'')::integer,\n          ''missile_name'',v_deflect_effect #>> ''{missile_context,missile_name}'',\n          ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n            ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n      END IF;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PREFLIGHT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_combat_effects$;

-- Extend and patch the player S-02 weapon receipt owner without replacing newer
-- Extra Attack, Flurry, Sneak Attack, ammunition, and resource synchronization logic.
DO $patch_s02_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );

  v_old:='  v_new_ki_state jsonb;';
  v_new:=v_old||E'\n  v_deflect_triggered boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_free_hand boolean:=false;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_reaction_available boolean:=false;\n  v_deflect_monk_level integer:=0;\n  v_deflect_window_id uuid;\n  v_deflect_revision bigint;\n  v_deflect_pending jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT FOUND OR v_encounter.status<>''active''\n     OR v_encounter.created_by IS NULL THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_S02_ATTACK_ENCOUNTER_NOT_ACTIVE'');\n  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (SELECT 1 FROM gm_combat.deflect_missile_windows_2014 w\n      WHERE w.room_id=p_room_id AND w.encounter_id=p_encounter_id\n        AND w.status IN (''pending'',''deflected'',''caught'')\n        AND w.attack_receipt_id IS DISTINCT FROM p_receipt_id) THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'');\n  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF coalesce((v_attack->>''sneak_attack_applied'')::boolean,false) THEN';
  v_new:=E'  -- S-02 receipts contain only weapon attacks. A positive normal range therefore\n  -- identifies a ranged weapon attack (including a thrown weapon), not a spell attack.\n  IF v_hit AND NOT v_monk_flurry\n     AND coalesce(v_attack->>''range_normal_ft'','''') ~ ''^[1-9][0-9]*$''\n     AND v_target.actor_type=''player''\n     AND translate(lower(coalesce(v_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n     AND coalesce(v_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n     AND (v_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n     AND v_target.hit_points>0\n     AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n       WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n         IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n    SELECT reaction_available INTO v_deflect_reaction_available\n      FROM gm_combat.combatant_reaction_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_target.actor_id FOR UPDATE;\n    IF coalesce(v_deflect_reaction_available,false) THEN\n      v_deflect_monk_level:=(v_target.sheet_snapshot->>''level'')::integer;\n      v_deflect_catchable:=\n        (coalesce((v_attack->>''ammunition_required'')::boolean,false)\n          AND nullif(v_attack->>''ammunition_name'','''') IS NOT NULL)\n        OR coalesce((v_attack->>''thrown_attack'')::boolean,false)\n        OR lower(coalesce(v_attack->>''weapon_name'','''')) IN\n          (''dagger'',''hançer'',''handaxe'',''el baltası'',''light hammer'',''hafif çekiç'',\n           ''dart'',''ok'',''arrow'',''javelin'',''mızrak'',''spear'',''trident'',''üç dişli mızrak'',''net'',''ağ'');\n      IF jsonb_typeof(v_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n        SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n          INTO v_deflect_hands_used,v_deflect_two_handed\n          FROM jsonb_array_elements(v_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n      END IF;\n      v_deflect_free_hand:=(v_deflect_hands_used<2 AND NOT v_deflect_two_handed);\n      v_deflect_triggered:=true;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_TRIGGER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,';
  v_new:='    ''amount'',CASE WHEN v_hit AND NOT v_deflect_triggered THEN v_damage ELSE 0 END,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_HOLD_DAMAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  UPDATE gm_s02.receipts\n     SET v5_combat_applied_at=clock_timestamp(),\n         v5_combat_operation_id=p_operation_id,\n         v5_combat_apply_result=v_result\n   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;';
  v_new:=E'  IF v_deflect_triggered THEN\n    SELECT revision INTO v_deflect_revision FROM gm_combat.encounters\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;\n    v_deflect_window_id:=gen_random_uuid();\n    INSERT INTO gm_combat.deflect_missile_windows_2014(\n      window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n      attack_receipt_id,incoming_damage,damage_type,magical,weapon_name,missile_name,\n      catchable,free_hand_available,expected_revision\n    ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_target.actor_id,p_member_id::text,\n      ''s02_attack'',p_receipt_id,v_damage,v_damage_type,v_magical,\n      coalesce(v_attack->>''weapon_name'',''Menzilli silah''),\n      coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      v_deflect_catchable,v_deflect_free_hand,v_deflect_revision);\n    v_deflect_pending:=jsonb_build_object(\n      ''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n      ''receipt_id'',p_receipt_id,''window_id'',v_deflect_window_id,\n      ''attack_outcome'',''hit'',''attack_result'',v_attack,\n      ''damage_held'',v_damage,''target_actor_id'',v_target.actor_id,\n      ''target_name'',v_target.display_name,\n      ''missile_name'',coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n        ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n    UPDATE gm_s02.receipts\n       SET v5_combat_applied_at=clock_timestamp(),\n           v5_combat_operation_id=p_operation_id,\n           v5_combat_apply_result=v_deflect_pending\n     WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;\n    RETURN v_deflect_pending;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_attack$;

CREATE OR REPLACE FUNCTION public.s02_get_pending_deflect_missiles_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_targets jsonb:='[]'::jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status IN ('pending','deflected','caught')
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',actor_id,'name',display_name,'actor_type',actor_type,
      'armor_class',armor_class
    ) ORDER BY display_name),'[]'::jsonb)
    INTO v_targets
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id<>v_member::text AND hit_points>0;
  RETURN jsonb_build_object(
    'status',v_window.status,'window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),
      CASE WHEN v_window.attacker_actor_id LIKE 'gm:%' THEN 'Oyun Yöneticisi'
           ELSE 'Saldıran yaratık' END),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'weapon_name',v_window.weapon_name,'missile_name',v_window.missile_name,
    'catchable',v_window.catchable AND v_window.free_hand_available,
    'free_hand_available',v_window.free_hand_available,
    'reduction_roll',v_window.reduction_roll,'reduction_total',v_window.reduction_total,
    'damage_after_reduction',v_window.damage_after_reduction,
    'caught',v_window.caught,'result',v_window.result,
    'throw_targets',v_targets
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) TO authenticated;


CREATE OR REPLACE FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_attacker_size integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_attacker_token_count integer;
  v_hostile record;
  v_hostile_size integer;
  v_gap_x integer;
  v_gap_y integer;
BEGIN
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;
  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  IF NOT FOUND OR v_attacker.hit_points<=0 OR v_attacker.actor_type<>'player' THEN
    RETURN false;
  END IF;
  SELECT count(*),min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_attacker_token_count,v_attacker_x,v_attacker_y,v_attacker_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_attacker_actor_id;
  IF v_attacker_token_count<>1 OR v_attacker_x IS NULL OR v_attacker_y IS NULL
     OR lower(coalesce(v_attacker_token->>'kind',''))<>'pc' THEN
    RETURN false;
  END IF;
  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_attacker.sheet_snapshot);
  IF v_attacker_size IS NULL THEN RETURN false; END IF;

  FOR v_hostile IN
    SELECT c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot,
           count(*) token_count,
           min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END) token_x,
           min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END) token_y,
           min(lower(coalesce(e.value->>'kind',''))) token_kind
      FROM gm_combat.combatant_states c
      JOIN LATERAL jsonb_array_elements(v_scene.scene_json->'entities') e(value)
        ON e.value->>'actorId'=c.actor_id
     WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
       AND c.actor_id<>p_attacker_actor_id AND c.hit_points>0
       AND lower(coalesce(e.value->>'kind','')) IN ('enemy','ally','pc')
       AND c.actor_type IN ('player','npc')
     GROUP BY c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot
  LOOP
    IF v_hostile.token_count<>1 OR v_hostile.token_x IS NULL OR v_hostile.token_y IS NULL
       OR (v_hostile.actor_type='player' AND v_hostile.token_kind<>'pc')
       OR (v_hostile.actor_type='npc' AND v_hostile.token_kind='pc')
       OR v_hostile.token_kind<>'enemy' THEN
      CONTINUE;
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_hostile.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) THEN
      CONTINUE;
    END IF;
    v_hostile_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_hostile.actor_type,v_hostile.sheet_snapshot
    );
    IF v_hostile_size IS NULL THEN CONTINUE; END IF;
    v_gap_x:=greatest(0,v_attacker_x-(v_hostile.token_x+v_hostile_size-1),
      v_hostile.token_x-(v_attacker_x+v_attacker_size-1));
    v_gap_y:=greatest(0,v_attacker_y-(v_hostile.token_y+v_hostile_size-1),
      v_hostile.token_y-(v_attacker_y+v_attacker_size-1));
    IF greatest(v_gap_x,v_gap_y)*5<=5
       AND gm_scene.combatant_can_see_actor_2014(
         p_room_id,p_encounter_id,v_hostile.actor_id,p_attacker_actor_id
       ) THEN
      RETURN true;
    END IF;
  END LOOP;
  RETURN false;
END;
$fn$;
ALTER FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_resolve_deflect_missiles_2014(
  p_code text,
  p_invite text,
  p_window_id uuid,
  p_decision text,
  p_throw_target_actor_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_monk gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_character jsonb;
  v_new_ki_state jsonb;
  v_ki_remaining integer;
  v_level integer;
  v_dex integer;
  v_dex_mod integer;
  v_prof integer;
  v_reduction_roll integer;
  v_reduction integer;
  v_damage_after integer;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_status text;
  v_old_role text;
  v_old_deflect_window_id text;
  v_command_id uuid;
  v_operation_id uuid;
  v_request_id uuid;
  v_key text;
  v_digest text;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_count integer;
  v_to_count integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_from_size integer;
  v_to_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_cover jsonb;
  v_target_ac integer;
  v_disadvantage boolean:=false;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_dice_sides integer;
  v_dice_count integer;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_sum integer:=0;
  v_attack_bonus integer;
  v_attack_total integer;
  v_hit boolean:=false;
  v_critical boolean:=false;
  v_i integer;
  v_damage integer:=0;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('deflect','pass','catch','drop','throw') THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','DEFLECT_MISSILES_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_monk FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_monk.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_MONK_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_monk.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[3-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_PLAYER_BINDING_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 3 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_LEVEL_INVALID');
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_monk.conditions,'[]'::jsonb)) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
      IN ('incapacitated','unconscious','paralyzed','petrified','stunned')) THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_INCAPACITATED');
  END IF;

  IF p_decision IN ('deflect','pass') THEN
    IF v_window.status<>'pending' THEN
      IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
        RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
      END IF;
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_WINDOW_ALREADY_RESOLVED');
    END IF;
    IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_REVISION_CHANGED');
    END IF;
    IF p_decision='deflect' THEN
      SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text FOR UPDATE;
      IF NOT FOUND OR NOT v_reaction.reaction_available THEN
        RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_REACTION_UNAVAILABLE');
      END IF;
      v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
        nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
      v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
      v_reduction_roll:=1+floor(random()*10)::integer;
      v_reduction:=greatest(0,v_reduction_roll+v_dex_mod+v_level);
      v_damage_after:=greatest(0,v_window.incoming_damage-v_reduction);
    ELSE
      v_reduction_roll:=0;v_reduction:=0;v_damage_after:=v_window.incoming_damage;
    END IF;

    IF v_window.source_kind='s02_attack' THEN
      v_effect:=jsonb_build_object(
        'type','damage','target_actor_id',v_window.target_actor_id,
        'source_actor_id',v_window.attacker_actor_id,
        'amount',v_damage_after,'damage_type',v_window.damage_type,
        'magical',v_window.magical
      );
    ELSE
      v_effect:=(coalesce(v_window.source_effect,'{}'::jsonb) - 'missile_context')
        ||jsonb_build_object(
          'amount',v_damage_after,
          'magical',coalesce((v_window.source_effect #>> '{missile_context,magical}')::boolean,false)
        );
    END IF;
    v_effects:=jsonb_build_array(v_effect);
    v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
    v_key:='deflect-missiles:'||p_window_id::text||':damage';
    v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
    v_old_role:=current_setting('request.jwt.claim.role',true);
    PERFORM set_config('request.jwt.claim.role','service_role',true);
    v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
    PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
    v_result:=public.gm_v5_apply_combat_effects_v1(
      v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
      v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
      v_key,v_digest,v_effects
    );
    PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
    PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
    IF v_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_result;
    END IF;
    IF p_decision='deflect' THEN
      UPDATE gm_combat.combatant_reaction_states
         SET reaction_available=false,last_spent_at=clock_timestamp(),
             revision=revision+1,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text AND reaction_available=true;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_REACTION_ATOMIC_SPEND_FAILED'; END IF;
    END IF;

    v_status:=CASE WHEN p_decision='pass' THEN 'passed'
      WHEN v_damage_after=0 AND v_window.catchable AND v_window.free_hand_available THEN 'deflected'
      ELSE 'resolved' END;
    v_result:=jsonb_build_object(
      'decision',p_decision,'reduction_roll',v_reduction_roll,
      'reduction_total',v_reduction,'incoming_damage',v_window.incoming_damage,
      'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
      'reaction_spent',p_decision='deflect',
      'catch_available',v_status='deflected',
      'missile_name',v_window.missile_name,
      'combat_result',v_result,
      'resulting_revision',v_result->'resulting_revision'
    );
    IF v_window.source_kind='s02_attack' THEN
      UPDATE gm_s02.receipts
         SET v5_combat_apply_result=jsonb_build_object(
           'contract_version','GM_OWNER_RESULT_V1','status','committed',
           'receipt_id',v_window.attack_receipt_id,
           'original_operation_id',v5_combat_operation_id,
           'attack_outcome','hit','attack_result',result,
           'combat_result',v_result->'combat_result',
           'deflect_missiles',v_result,
           'resulting_revision',v_result->'resulting_revision',
           'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
             'action','query_operation','retry_after_ms',0)
         )
       WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
         AND v5_combat_operation_id IS NOT NULL;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status=v_status,last_decision=p_decision,
           reduction_roll=v_reduction_roll,reduction_total=v_reduction,
           damage_after_reduction=v_damage_after,result=v_result,
           expected_revision=coalesce((v_result->>'resulting_revision')::bigint,v_encounter.revision),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
  END IF;

  IF p_decision IN ('catch','drop') THEN
    IF v_window.status<>'deflected' OR v_window.damage_after_reduction<>0
       OR NOT v_window.catchable OR NOT v_window.free_hand_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_CATCH_NOT_AVAILABLE');
    END IF;
    IF p_decision='catch' THEN
      UPDATE gm_combat.deflect_missile_windows_2014
         SET status='caught',caught=true,last_decision='catch',
             result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',true),
             updated_at=clock_timestamp()
       WHERE window_id=p_window_id;
      RETURN jsonb_build_object('status','caught','window_id',p_window_id,
        'missile_name',v_window.missile_name);
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status='resolved',last_decision='drop',
           result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',false),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status','resolved','window_id',p_window_id,'caught',false);
  END IF;

  -- The caught missile may be thrown as part of the same reaction. Range,
  -- target AC, cover, DEX/proficiency, attack roll, Ki and damage are server-owned.
  IF v_window.status<>'caught' OR NOT v_window.caught
     OR nullif(btrim(coalesce(p_throw_target_actor_id,'')),'') IS NULL
     OR p_throw_target_actor_id=v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_NOT_AVAILABLE');
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=p_throw_target_actor_id FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TARGET_INVALID');
  END IF;
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_window.encounter_id::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_GRID_REQUIRED');
  END IF;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_from_count,v_from_x,v_from_y,v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_to_count,v_to_x,v_to_y,v_to_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_throw_target_actor_id;
  IF coalesce(v_from_count,0)<>1 OR coalesce(v_to_count,0)<>1
     OR v_from_x IS NULL OR v_from_y IS NULL OR v_to_x IS NULL OR v_to_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_NOT_MAPPED');
  END IF;
  IF (v_monk.actor_type='player' AND lower(coalesce(v_from_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='player' AND lower(coalesce(v_to_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='npc' AND lower(coalesce(v_to_token->>'kind',''))='pc') THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_KIND_INVALID');
  END IF;
  v_from_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_monk.sheet_snapshot);
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_ACTOR_SIZE_UNKNOWN');
  END IF;
  v_gap_x:=greatest(0,v_from_x-(v_to_x+v_to_size-1),v_to_x-(v_from_x+v_from_size-1));
  v_gap_y:=greatest(0,v_from_y-(v_to_y+v_to_size-1),v_to_y-(v_from_y+v_from_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_OUT_OF_RANGE',
      'distance_ft',v_distance_ft,'normal_range_ft',20,'long_range_ft',60);
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room.id,v_window.encounter_id,v_member::text,p_throw_target_actor_id
  );
  IF v_cover->>'cover_level'='total' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOTAL_COVER');
  END IF;
  v_disadvantage:=v_distance_ft>20 OR gm_scene.dodge_attack_disadvantage_2014(
    v_room.id,v_window.encounter_id,p_throw_target_actor_id,v_member::text
  ) OR gm_scene.ranged_attack_close_hostile_disadvantage_2014(
    v_room.id,v_window.encounter_id,v_member::text
  );
  v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
    nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
  v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
  v_prof:=2+floor((v_level-1)::numeric/4)::integer;
  v_attack_bonus:=v_dex_mod+v_prof;
  v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_disadvantage THEN 1+floor(random()*20)::integer ELSE NULL END;
  v_natural:=CASE WHEN v_natural_b IS NULL THEN v_natural_a ELSE least(v_natural_a,v_natural_b) END;
  v_attack_total:=v_natural+v_dex_mod+v_prof;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice_sides:=CASE WHEN v_level>=17 THEN 10 WHEN v_level>=11 THEN 8
    WHEN v_level>=5 THEN 6 ELSE 4 END;
  v_dice_count:=CASE WHEN v_critical THEN 2 ELSE 1 END;
  IF v_hit THEN
    FOR v_i IN 1..v_dice_count LOOP
      v_reduction_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_reduction_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_reduction_roll);
    END LOOP;
    v_damage:=greatest(0,v_damage_sum+v_dex_mod);
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_NO_KI');
  END IF;
  v_ki_remaining:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_CHARACTER_MISSING'; END IF;
  v_new_ki_state:=jsonb_build_object('max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_SYNC_FAILED'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
      coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_APPROVED_SHEET_SYNC_FAILED'; END IF;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
      coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
      jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
        'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','damage','target_actor_id',p_throw_target_actor_id,
    'source_actor_id',v_member::text,'amount',v_damage,
    'damage_type',v_window.damage_type,'magical',v_window.magical
  ));
  v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
  v_key:='deflect-missiles:'||p_window_id::text||':throw';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||p_throw_target_actor_id,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
  PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBAT_APPLY_FAILED: %',v_result->>'error_code';
  END IF;
  v_result:=jsonb_build_object(
    'missile_name',v_window.missile_name,'target_actor_id',p_throw_target_actor_id,
    'attack_d20',CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END,
    'attack_total',v_attack_total,'attack_bonus',v_dex_mod+v_prof,
    'target_ac',v_target_ac,'distance_ft',v_distance_ft,
    'normal_range_ft',20,'long_range_ft',60,
    'disadvantage',v_disadvantage,'critical',v_critical,'hit',v_hit,
    'damage_dice_sides',v_dice_sides,'damage_dice',v_damage_dice,
    'damage',v_damage,'damage_type',v_window.damage_type,
    'ki_spent',1,'ki_remaining',v_ki_remaining,
    'combat_result',v_result
  );
  UPDATE gm_combat.deflect_missile_windows_2014
     SET status='thrown',last_decision='throw',result=coalesce(result,'{}'::jsonb)||jsonb_build_object('throw_result',v_result),
         updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status','thrown','window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) TO authenticated;

DO $patch_deflect_idempotency$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)'::regprocedure
  );
  v_old:=E'  IF p_decision IN (''deflect'',''pass'') THEN';
  v_new:=E'  IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL AND (\n'
    ||E'       (p_decision=''deflect'' AND v_window.status IN (''deflected'',''resolved''))\n'
    ||E'       OR (p_decision=''pass'' AND v_window.status=''passed'')\n'
    ||E'       OR (p_decision=''catch'' AND v_window.status=''caught'')\n'
    ||E'       OR (p_decision=''drop'' AND v_window.status=''resolved'')\n'
    ||E'       OR (p_decision=''throw'' AND v_window.status=''thrown'')) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''duplicate'',''window_id'',p_window_id,\n'
    ||E'      ''stage'',v_window.status,''result'',v_window.result);\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_IDEMPOTENCY_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_deflect_idempotency$;

NOTIFY pgrst,'reload schema';
COMMIT;
') THEN\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n        ''error_code'',''DEFLECT_MISSILES_ATTACK_CONTEXT_INVALID'');\n    END IF;\n    SELECT * INTO v_deflect_target FROM gm_combat.combatant_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_deflect_effect->>''target_actor_id'' FOR UPDATE;\n    IF FOUND AND v_deflect_target.actor_type=''player''\n       AND translate(lower(coalesce(v_deflect_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n       AND coalesce(v_deflect_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n       AND (v_deflect_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n       AND v_deflect_target.hit_points>0\n       AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_deflect_target.conditions,''[]''::jsonb)) c(value)\n         WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n           IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n      SELECT * INTO v_deflect_reaction FROM gm_combat.combatant_reaction_states\n       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n         AND actor_id=v_deflect_target.actor_id FOR UPDATE;\n      IF FOUND AND v_deflect_reaction.reaction_available THEN\n        v_deflect_catchable:=coalesce((v_deflect_effect #>> ''{missile_context,missile_catchable}'')::boolean,false);\n        IF jsonb_typeof(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n          SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n            INTO v_deflect_hands_used,v_deflect_two_handed\n            FROM jsonb_array_elements(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n        END IF;\n        v_deflect_window_id:=gen_random_uuid();\n        INSERT INTO gm_combat.deflect_missile_windows_2014(\n          window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n          source_idempotency_key,source_effect,incoming_damage,damage_type,magical,\n          weapon_name,missile_name,catchable,free_hand_available,expected_revision\n        ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_deflect_target.actor_id,\n          coalesce(v_deflect_effect->>''source_actor_id'',''gm:''||p_gm_user_id::text),''gm_effect'',\n          p_idempotency_key,v_deflect_effect,(v_deflect_effect->>''amount'')::integer,\n          lower(v_deflect_effect->>''damage_type''),coalesce((v_deflect_effect #>> ''{missile_context,magical}'')::boolean,false),\n          nullif(v_deflect_effect #>> ''{missile_context,weapon_name}'',''''),v_deflect_effect #>> ''{missile_context,missile_name}'',\n          v_deflect_catchable,(v_deflect_hands_used<2 AND NOT v_deflect_two_handed),p_expected_revision);\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window_id,\n          ''target_actor_id'',v_deflect_target.actor_id,\n          ''damage_held'',(v_deflect_effect->>''amount'')::integer,\n          ''missile_name'',v_deflect_effect #>> ''{missile_context,missile_name}'',\n          ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n            ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n      END IF;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PREFLIGHT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_combat_effects$;

-- Extend and patch the player S-02 weapon receipt owner without replacing newer
-- Extra Attack, Flurry, Sneak Attack, ammunition, and resource synchronization logic.
DO $patch_s02_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );

  v_old:='  v_new_ki_state jsonb;';
  v_new:=v_old||E'\n  v_deflect_triggered boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_free_hand boolean:=false;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_reaction_available boolean:=false;\n  v_deflect_monk_level integer:=0;\n  v_deflect_window_id uuid;\n  v_deflect_revision bigint;\n  v_deflect_pending jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT FOUND OR v_encounter.status<>''active''\n     OR v_encounter.created_by IS NULL THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_S02_ATTACK_ENCOUNTER_NOT_ACTIVE'');\n  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (SELECT 1 FROM gm_combat.deflect_missile_windows_2014 w\n      WHERE w.room_id=p_room_id AND w.encounter_id=p_encounter_id\n        AND w.status IN (''pending'',''deflected'',''caught'')\n        AND w.attack_receipt_id IS DISTINCT FROM p_receipt_id) THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'');\n  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF coalesce((v_attack->>''sneak_attack_applied'')::boolean,false) THEN';
  v_new:=E'  -- S-02 receipts contain only weapon attacks. A positive normal range therefore\n  -- identifies a ranged weapon attack (including a thrown weapon), not a spell attack.\n  IF v_hit AND NOT v_monk_flurry\n     AND coalesce(v_attack->>''range_normal_ft'','''') ~ ''^[1-9][0-9]*$''\n     AND v_target.actor_type=''player''\n     AND translate(lower(coalesce(v_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n     AND coalesce(v_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n     AND (v_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n     AND v_target.hit_points>0\n     AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n       WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n         IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n    SELECT reaction_available INTO v_deflect_reaction_available\n      FROM gm_combat.combatant_reaction_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_target.actor_id FOR UPDATE;\n    IF coalesce(v_deflect_reaction_available,false) THEN\n      v_deflect_monk_level:=(v_target.sheet_snapshot->>''level'')::integer;\n      v_deflect_catchable:=\n        (coalesce((v_attack->>''ammunition_required'')::boolean,false)\n          AND nullif(v_attack->>''ammunition_name'','''') IS NOT NULL)\n        OR coalesce((v_attack->>''thrown_attack'')::boolean,false)\n        OR lower(coalesce(v_attack->>''weapon_name'','''')) IN\n          (''dagger'',''hançer'',''handaxe'',''el baltası'',''light hammer'',''hafif çekiç'',\n           ''dart'',''ok'',''arrow'',''javelin'',''mızrak'',''spear'',''trident'',''üç dişli mızrak'',''net'',''ağ'');\n      IF jsonb_typeof(v_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n        SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n          INTO v_deflect_hands_used,v_deflect_two_handed\n          FROM jsonb_array_elements(v_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n      END IF;\n      v_deflect_free_hand:=(v_deflect_hands_used<2 AND NOT v_deflect_two_handed);\n      v_deflect_triggered:=true;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_TRIGGER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,';
  v_new:='    ''amount'',CASE WHEN v_hit AND NOT v_deflect_triggered THEN v_damage ELSE 0 END,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_HOLD_DAMAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  UPDATE gm_s02.receipts\n     SET v5_combat_applied_at=clock_timestamp(),\n         v5_combat_operation_id=p_operation_id,\n         v5_combat_apply_result=v_result\n   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;';
  v_new:=E'  IF v_deflect_triggered THEN\n    SELECT revision INTO v_deflect_revision FROM gm_combat.encounters\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;\n    v_deflect_window_id:=gen_random_uuid();\n    INSERT INTO gm_combat.deflect_missile_windows_2014(\n      window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n      attack_receipt_id,incoming_damage,damage_type,magical,weapon_name,missile_name,\n      catchable,free_hand_available,expected_revision\n    ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_target.actor_id,p_member_id::text,\n      ''s02_attack'',p_receipt_id,v_damage,v_damage_type,v_magical,\n      coalesce(v_attack->>''weapon_name'',''Menzilli silah''),\n      coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      v_deflect_catchable,v_deflect_free_hand,v_deflect_revision);\n    v_deflect_pending:=jsonb_build_object(\n      ''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n      ''receipt_id'',p_receipt_id,''window_id'',v_deflect_window_id,\n      ''attack_outcome'',''hit'',''attack_result'',v_attack,\n      ''damage_held'',v_damage,''target_actor_id'',v_target.actor_id,\n      ''target_name'',v_target.display_name,\n      ''missile_name'',coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n        ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n    UPDATE gm_s02.receipts\n       SET v5_combat_applied_at=clock_timestamp(),\n           v5_combat_operation_id=p_operation_id,\n           v5_combat_apply_result=v_deflect_pending\n     WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;\n    RETURN v_deflect_pending;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_attack$;

CREATE OR REPLACE FUNCTION public.s02_get_pending_deflect_missiles_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_targets jsonb:='[]'::jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status IN ('pending','deflected','caught')
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',actor_id,'name',display_name,'actor_type',actor_type,
      'armor_class',armor_class
    ) ORDER BY display_name),'[]'::jsonb)
    INTO v_targets
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id<>v_member::text AND hit_points>0;
  RETURN jsonb_build_object(
    'status',v_window.status,'window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),
      CASE WHEN v_window.attacker_actor_id LIKE 'gm:%' THEN 'Oyun Yöneticisi'
           ELSE 'Saldıran yaratık' END),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'weapon_name',v_window.weapon_name,'missile_name',v_window.missile_name,
    'catchable',v_window.catchable AND v_window.free_hand_available,
    'free_hand_available',v_window.free_hand_available,
    'reduction_roll',v_window.reduction_roll,'reduction_total',v_window.reduction_total,
    'damage_after_reduction',v_window.damage_after_reduction,
    'caught',v_window.caught,'result',v_window.result,
    'throw_targets',v_targets
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) TO authenticated;


CREATE OR REPLACE FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_attacker_size integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_attacker_token_count integer;
  v_hostile record;
  v_hostile_size integer;
  v_gap_x integer;
  v_gap_y integer;
BEGIN
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;
  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  IF NOT FOUND OR v_attacker.hit_points<=0 OR v_attacker.actor_type<>'player' THEN
    RETURN false;
  END IF;
  SELECT count(*),min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_attacker_token_count,v_attacker_x,v_attacker_y,v_attacker_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_attacker_actor_id;
  IF v_attacker_token_count<>1 OR v_attacker_x IS NULL OR v_attacker_y IS NULL
     OR lower(coalesce(v_attacker_token->>'kind',''))<>'pc' THEN
    RETURN false;
  END IF;
  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_attacker.sheet_snapshot);
  IF v_attacker_size IS NULL THEN RETURN false; END IF;

  FOR v_hostile IN
    SELECT c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot,
           count(*) token_count,
           min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END) token_x,
           min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END) token_y,
           min(lower(coalesce(e.value->>'kind',''))) token_kind
      FROM gm_combat.combatant_states c
      JOIN LATERAL jsonb_array_elements(v_scene.scene_json->'entities') e(value)
        ON e.value->>'actorId'=c.actor_id
     WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
       AND c.actor_id<>p_attacker_actor_id AND c.hit_points>0
       AND lower(coalesce(e.value->>'kind','')) IN ('enemy','ally','pc')
       AND c.actor_type IN ('player','npc')
     GROUP BY c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot
  LOOP
    IF v_hostile.token_count<>1 OR v_hostile.token_x IS NULL OR v_hostile.token_y IS NULL
       OR (v_hostile.actor_type='player' AND v_hostile.token_kind<>'pc')
       OR (v_hostile.actor_type='npc' AND v_hostile.token_kind='pc')
       OR v_hostile.token_kind<>'enemy' THEN
      CONTINUE;
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_hostile.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) THEN
      CONTINUE;
    END IF;
    v_hostile_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_hostile.actor_type,v_hostile.sheet_snapshot
    );
    IF v_hostile_size IS NULL THEN CONTINUE; END IF;
    v_gap_x:=greatest(0,v_attacker_x-(v_hostile.token_x+v_hostile_size-1),
      v_hostile.token_x-(v_attacker_x+v_attacker_size-1));
    v_gap_y:=greatest(0,v_attacker_y-(v_hostile.token_y+v_hostile_size-1),
      v_hostile.token_y-(v_attacker_y+v_attacker_size-1));
    IF greatest(v_gap_x,v_gap_y)*5<=5
       AND gm_scene.combatant_can_see_actor_2014(
         p_room_id,p_encounter_id,v_hostile.actor_id,p_attacker_actor_id
       ) THEN
      RETURN true;
    END IF;
  END LOOP;
  RETURN false;
END;
$fn$;
ALTER FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_resolve_deflect_missiles_2014(
  p_code text,
  p_invite text,
  p_window_id uuid,
  p_decision text,
  p_throw_target_actor_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_monk gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_character jsonb;
  v_new_ki_state jsonb;
  v_ki_remaining integer;
  v_level integer;
  v_dex integer;
  v_dex_mod integer;
  v_prof integer;
  v_reduction_roll integer;
  v_reduction integer;
  v_damage_after integer;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_status text;
  v_old_role text;
  v_old_deflect_window_id text;
  v_command_id uuid;
  v_operation_id uuid;
  v_request_id uuid;
  v_key text;
  v_digest text;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_count integer;
  v_to_count integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_from_size integer;
  v_to_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_cover jsonb;
  v_target_ac integer;
  v_disadvantage boolean:=false;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_dice_sides integer;
  v_dice_count integer;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_sum integer:=0;
  v_attack_bonus integer;
  v_attack_total integer;
  v_hit boolean:=false;
  v_critical boolean:=false;
  v_i integer;
  v_damage integer:=0;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('deflect','pass','catch','drop','throw') THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','DEFLECT_MISSILES_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_monk FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_monk.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_MONK_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_monk.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[3-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_PLAYER_BINDING_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 3 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_LEVEL_INVALID');
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_monk.conditions,'[]'::jsonb)) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
      IN ('incapacitated','unconscious','paralyzed','petrified','stunned')) THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_INCAPACITATED');
  END IF;

  IF p_decision IN ('deflect','pass') THEN
    IF v_window.status<>'pending' THEN
      IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
        RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
      END IF;
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_WINDOW_ALREADY_RESOLVED');
    END IF;
    IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_REVISION_CHANGED');
    END IF;
    IF p_decision='deflect' THEN
      SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text FOR UPDATE;
      IF NOT FOUND OR NOT v_reaction.reaction_available THEN
        RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_REACTION_UNAVAILABLE');
      END IF;
      v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
        nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
      v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
      v_reduction_roll:=1+floor(random()*10)::integer;
      v_reduction:=greatest(0,v_reduction_roll+v_dex_mod+v_level);
      v_damage_after:=greatest(0,v_window.incoming_damage-v_reduction);
    ELSE
      v_reduction_roll:=0;v_reduction:=0;v_damage_after:=v_window.incoming_damage;
    END IF;

    IF v_window.source_kind='s02_attack' THEN
      v_effect:=jsonb_build_object(
        'type','damage','target_actor_id',v_window.target_actor_id,
        'source_actor_id',v_window.attacker_actor_id,
        'amount',v_damage_after,'damage_type',v_window.damage_type,
        'magical',v_window.magical
      );
    ELSE
      v_effect:=(coalesce(v_window.source_effect,'{}'::jsonb) - 'missile_context')
        ||jsonb_build_object(
          'amount',v_damage_after,
          'magical',coalesce((v_window.source_effect #>> '{missile_context,magical}')::boolean,false)
        );
    END IF;
    v_effects:=jsonb_build_array(v_effect);
    v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
    v_key:='deflect-missiles:'||p_window_id::text||':damage';
    v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
    v_old_role:=current_setting('request.jwt.claim.role',true);
    PERFORM set_config('request.jwt.claim.role','service_role',true);
    v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
    PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
    v_result:=public.gm_v5_apply_combat_effects_v1(
      v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
      v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
      v_key,v_digest,v_effects
    );
    PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
    PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
    IF v_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_result;
    END IF;
    IF p_decision='deflect' THEN
      UPDATE gm_combat.combatant_reaction_states
         SET reaction_available=false,last_spent_at=clock_timestamp(),
             revision=revision+1,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text AND reaction_available=true;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_REACTION_ATOMIC_SPEND_FAILED'; END IF;
    END IF;

    v_status:=CASE WHEN p_decision='pass' THEN 'passed'
      WHEN v_damage_after=0 AND v_window.catchable AND v_window.free_hand_available THEN 'deflected'
      ELSE 'resolved' END;
    v_result:=jsonb_build_object(
      'decision',p_decision,'reduction_roll',v_reduction_roll,
      'reduction_total',v_reduction,'incoming_damage',v_window.incoming_damage,
      'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
      'reaction_spent',p_decision='deflect',
      'catch_available',v_status='deflected',
      'missile_name',v_window.missile_name,
      'combat_result',v_result,
      'resulting_revision',v_result->'resulting_revision'
    );
    IF v_window.source_kind='s02_attack' THEN
      UPDATE gm_s02.receipts
         SET v5_combat_apply_result=jsonb_build_object(
           'contract_version','GM_OWNER_RESULT_V1','status','committed',
           'receipt_id',v_window.attack_receipt_id,
           'original_operation_id',v5_combat_operation_id,
           'attack_outcome','hit','attack_result',result,
           'combat_result',v_result->'combat_result',
           'deflect_missiles',v_result,
           'resulting_revision',v_result->'resulting_revision',
           'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
             'action','query_operation','retry_after_ms',0)
         )
       WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
         AND v5_combat_operation_id IS NOT NULL;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status=v_status,last_decision=p_decision,
           reduction_roll=v_reduction_roll,reduction_total=v_reduction,
           damage_after_reduction=v_damage_after,result=v_result,
           expected_revision=coalesce((v_result->>'resulting_revision')::bigint,v_encounter.revision),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
  END IF;

  IF p_decision IN ('catch','drop') THEN
    IF v_window.status<>'deflected' OR v_window.damage_after_reduction<>0
       OR NOT v_window.catchable OR NOT v_window.free_hand_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_CATCH_NOT_AVAILABLE');
    END IF;
    IF p_decision='catch' THEN
      UPDATE gm_combat.deflect_missile_windows_2014
         SET status='caught',caught=true,last_decision='catch',
             result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',true),
             updated_at=clock_timestamp()
       WHERE window_id=p_window_id;
      RETURN jsonb_build_object('status','caught','window_id',p_window_id,
        'missile_name',v_window.missile_name);
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status='resolved',last_decision='drop',
           result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',false),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status','resolved','window_id',p_window_id,'caught',false);
  END IF;

  -- The caught missile may be thrown as part of the same reaction. Range,
  -- target AC, cover, DEX/proficiency, attack roll, Ki and damage are server-owned.
  IF v_window.status<>'caught' OR NOT v_window.caught
     OR nullif(btrim(coalesce(p_throw_target_actor_id,'')),'') IS NULL
     OR p_throw_target_actor_id=v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_NOT_AVAILABLE');
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=p_throw_target_actor_id FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TARGET_INVALID');
  END IF;
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_window.encounter_id::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_GRID_REQUIRED');
  END IF;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_from_count,v_from_x,v_from_y,v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_to_count,v_to_x,v_to_y,v_to_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_throw_target_actor_id;
  IF coalesce(v_from_count,0)<>1 OR coalesce(v_to_count,0)<>1
     OR v_from_x IS NULL OR v_from_y IS NULL OR v_to_x IS NULL OR v_to_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_NOT_MAPPED');
  END IF;
  IF (v_monk.actor_type='player' AND lower(coalesce(v_from_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='player' AND lower(coalesce(v_to_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='npc' AND lower(coalesce(v_to_token->>'kind',''))='pc') THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_KIND_INVALID');
  END IF;
  v_from_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_monk.sheet_snapshot);
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_ACTOR_SIZE_UNKNOWN');
  END IF;
  v_gap_x:=greatest(0,v_from_x-(v_to_x+v_to_size-1),v_to_x-(v_from_x+v_from_size-1));
  v_gap_y:=greatest(0,v_from_y-(v_to_y+v_to_size-1),v_to_y-(v_from_y+v_from_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_OUT_OF_RANGE',
      'distance_ft',v_distance_ft,'normal_range_ft',20,'long_range_ft',60);
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room.id,v_window.encounter_id,v_member::text,p_throw_target_actor_id
  );
  IF v_cover->>'cover_level'='total' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOTAL_COVER');
  END IF;
  v_disadvantage:=v_distance_ft>20 OR gm_scene.dodge_attack_disadvantage_2014(
    v_room.id,v_window.encounter_id,p_throw_target_actor_id,v_member::text
  ) OR gm_scene.ranged_attack_close_hostile_disadvantage_2014(
    v_room.id,v_window.encounter_id,v_member::text
  );
  v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
    nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
  v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
  v_prof:=2+floor((v_level-1)::numeric/4)::integer;
  v_attack_bonus:=v_dex_mod+v_prof;
  v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_disadvantage THEN 1+floor(random()*20)::integer ELSE NULL END;
  v_natural:=CASE WHEN v_natural_b IS NULL THEN v_natural_a ELSE least(v_natural_a,v_natural_b) END;
  v_attack_total:=v_natural+v_dex_mod+v_prof;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice_sides:=CASE WHEN v_level>=17 THEN 10 WHEN v_level>=11 THEN 8
    WHEN v_level>=5 THEN 6 ELSE 4 END;
  v_dice_count:=CASE WHEN v_critical THEN 2 ELSE 1 END;
  IF v_hit THEN
    FOR v_i IN 1..v_dice_count LOOP
      v_reduction_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_reduction_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_reduction_roll);
    END LOOP;
    v_damage:=greatest(0,v_damage_sum+v_dex_mod);
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_NO_KI');
  END IF;
  v_ki_remaining:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_CHARACTER_MISSING'; END IF;
  v_new_ki_state:=jsonb_build_object('max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_SYNC_FAILED'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
      coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_APPROVED_SHEET_SYNC_FAILED'; END IF;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
      coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
      jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
        'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','damage','target_actor_id',p_throw_target_actor_id,
    'source_actor_id',v_member::text,'amount',v_damage,
    'damage_type',v_window.damage_type,'magical',v_window.magical
  ));
  v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
  v_key:='deflect-missiles:'||p_window_id::text||':throw';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||p_throw_target_actor_id,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
  PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBAT_APPLY_FAILED: %',v_result->>'error_code';
  END IF;
  v_result:=jsonb_build_object(
    'missile_name',v_window.missile_name,'target_actor_id',p_throw_target_actor_id,
    'attack_d20',CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END,
    'attack_total',v_attack_total,'attack_bonus',v_dex_mod+v_prof,
    'target_ac',v_target_ac,'distance_ft',v_distance_ft,
    'normal_range_ft',20,'long_range_ft',60,
    'disadvantage',v_disadvantage,'critical',v_critical,'hit',v_hit,
    'damage_dice_sides',v_dice_sides,'damage_dice',v_damage_dice,
    'damage',v_damage,'damage_type',v_window.damage_type,
    'ki_spent',1,'ki_remaining',v_ki_remaining,
    'combat_result',v_result
  );
  UPDATE gm_combat.deflect_missile_windows_2014
     SET status='thrown',last_decision='throw',result=coalesce(result,'{}'::jsonb)||jsonb_build_object('throw_result',v_result),
         updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status','thrown','window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) TO authenticated;

DO $patch_deflect_idempotency$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)'::regprocedure
  );
  v_old:=E'  IF p_decision IN (''deflect'',''pass'') THEN';
  v_new:=E'  IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL AND (\n'
    ||E'       (p_decision=''deflect'' AND v_window.status IN (''deflected'',''resolved''))\n'
    ||E'       OR (p_decision=''pass'' AND v_window.status=''passed'')\n'
    ||E'       OR (p_decision=''catch'' AND v_window.status=''caught'')\n'
    ||E'       OR (p_decision=''drop'' AND v_window.status=''resolved'')\n'
    ||E'       OR (p_decision=''throw'' AND v_window.status=''thrown'')) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''duplicate'',''window_id'',p_window_id,\n'
    ||E'      ''stage'',v_window.status,''result'',v_window.result);\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_IDEMPOTENCY_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_deflect_idempotency$;

NOTIFY pgrst,'reload schema';
COMMIT;

  ),
  catchable boolean NOT NULL DEFAULT false,
  free_hand_available boolean NOT NULL DEFAULT false,
  expected_revision bigint NOT NULL CHECK (expected_revision >= 1),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','deflected','caught','passed','resolved','thrown')),
  reduction_roll integer CHECK (reduction_roll BETWEEN 0 AND 10),
  reduction_total integer CHECK (reduction_total >= 0),
  damage_after_reduction integer CHECK (damage_after_reduction BETWEEN 0 AND 99999),
  caught boolean NOT NULL DEFAULT false,
  last_decision text,
  result jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT deflect_missile_encounter_fk
    FOREIGN KEY (encounter_id)
    REFERENCES gm_combat.encounters(encounter_id) ON DELETE CASCADE
);

CREATE UNIQUE INDEX deflect_missile_receipt_unique_2014
  ON gm_combat.deflect_missile_windows_2014(attack_receipt_id)
  WHERE attack_receipt_id IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_effect_key_unique_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,source_idempotency_key)
  WHERE source_idempotency_key IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_one_open_window_2014
  ON gm_combat.deflect_missile_windows_2014(encounter_id)
  WHERE status IN ('pending','deflected','caught');
CREATE INDEX deflect_missile_target_pending_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,target_actor_id,status,created_at DESC);

ALTER TABLE gm_combat.deflect_missile_windows_2014 OWNER TO postgres;
ALTER TABLE gm_combat.deflect_missile_windows_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.deflect_missile_windows_2014 FROM PUBLIC,anon,authenticated,service_role;
COMMENT ON TABLE gm_combat.deflect_missile_windows_2014 IS
  'Server-owned D&D 5e 2014 Deflect Missiles reaction window. Damage is held until the target Monk resolves the reaction.';

-- Extend the generic V5 damage-owner path for explicitly identified GM/NPC ranged-weapon hits.
-- Existing untagged damage remains unchanged; generic damage is never guessed to be an attack.
DO $patch_combat_effects$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
  );

  v_old:='  v_now timestamptz := clock_timestamp();';
  v_new:=v_old||E'\n  v_deflect_effect jsonb;\n  v_deflect_target gm_combat.combatant_states%ROWTYPE;\n  v_deflect_reaction gm_combat.combatant_reaction_states%ROWTYPE;\n  v_deflect_window gm_combat.deflect_missile_windows_2014%ROWTYPE;\n  v_deflect_level integer;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_window_id uuid;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT EXISTS (SELECT 1 FROM gm_combat.combatant_states WHERE encounter_id=p_encounter_id) THEN\n    RAISE EXCEPTION ''V5_COMBATANT_STATE_NOT_SEEDED'';\n  END IF;';
  v_new:=E'  SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n   WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n     AND status IN (''pending'',''deflected'',''caught'') FOR UPDATE;\n  IF FOUND AND current_setting(''gm_combat.deflect_window_id'',true) IS DISTINCT FROM v_deflect_window.window_id::text\n     AND v_deflect_window.source_idempotency_key IS DISTINCT FROM p_idempotency_key THEN\n    RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n      ''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'',''window_id'',v_deflect_window.window_id);\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PENDING_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- GM ranged-reaction source-key replay must happen before the encounter
  -- revision guard because resolving the defender's reaction advances it.
  v_old:=E'  SELECT * INTO v_encounter FROM gm_combat.encounters\n   WHERE encounter_id=p_encounter_id AND room_id=p_room_id\n   FOR UPDATE;';
  v_new:=E'  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n'
    ||E'    SELECT value INTO v_deflect_effect FROM jsonb_array_elements(p_effects)\n'
    ||E'     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon'' LIMIT 1;\n'
    ||E'    IF v_deflect_effect IS NOT NULL THEN\n'
    ||E'      SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n'
    ||E'       WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n'
    ||E'      IF FOUND THEN\n'
    ||E'        IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n'
    ||E'           OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n'
    ||E'            ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n'
    ||E'        END IF;\n'
    ||E'        IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n'
    ||E'            ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'            ''target_actor_id'',v_deflect_window.target_actor_id,\n'
    ||E'            ''damage_held'',v_deflect_window.incoming_damage,''stage'',v_deflect_window.status);\n'
    ||E'        END IF;\n'
    ||E'        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n'
    ||E'          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'          ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n'
    ||E'      END IF;\n'
    ||E'    END IF;\n'
    ||E'  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_GM_REPLAY_EARLY_LOOKUP_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  FOR v_effect IN SELECT value FROM jsonb_array_elements(p_effects)\n  LOOP';
  v_new:=E'  -- A GM/NPC ranged-weapon hit must be tagged explicitly by the attack resolver.\n  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n    SELECT value INTO v_deflect_effect\n      FROM jsonb_array_elements(p_effects)\n     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon''\n     LIMIT 1;\n  END IF;\n  IF v_deflect_effect IS NOT NULL THEN\n    SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n     WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n    IF FOUND THEN\n      IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n         OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n          ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n      END IF;\n      IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n          ''target_actor_id'',v_deflect_window.target_actor_id,\n          ''damage_held'',v_deflect_window.incoming_damage,\n          ''stage'',v_deflect_window.status);\n      END IF;\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n        ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n        ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n    END IF;\n    IF jsonb_array_length(p_effects)<>1\n       OR coalesce(v_deflect_effect #>> ''{missile_context,missile_name}'','''')='''' THEN\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n        ''error_code'',''DEFLECT_MISSILES_ATTACK_CONTEXT_INVALID'');\n    END IF;\n    SELECT * INTO v_deflect_target FROM gm_combat.combatant_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_deflect_effect->>''target_actor_id'' FOR UPDATE;\n    IF FOUND AND v_deflect_target.actor_type=''player''\n       AND translate(lower(coalesce(v_deflect_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n       AND coalesce(v_deflect_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n       AND (v_deflect_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n       AND v_deflect_target.hit_points>0\n       AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_deflect_target.conditions,''[]''::jsonb)) c(value)\n         WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n           IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n      SELECT * INTO v_deflect_reaction FROM gm_combat.combatant_reaction_states\n       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n         AND actor_id=v_deflect_target.actor_id FOR UPDATE;\n      IF FOUND AND v_deflect_reaction.reaction_available THEN\n        v_deflect_catchable:=coalesce((v_deflect_effect #>> ''{missile_context,missile_catchable}'')::boolean,false);\n        IF jsonb_typeof(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n          SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n            INTO v_deflect_hands_used,v_deflect_two_handed\n            FROM jsonb_array_elements(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n        END IF;\n        v_deflect_window_id:=gen_random_uuid();\n        INSERT INTO gm_combat.deflect_missile_windows_2014(\n          window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n          source_idempotency_key,source_effect,incoming_damage,damage_type,magical,\n          weapon_name,missile_name,catchable,free_hand_available,expected_revision\n        ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_deflect_target.actor_id,\n          coalesce(v_deflect_effect->>''source_actor_id'',''gm:''||p_gm_user_id::text),''gm_effect'',\n          p_idempotency_key,v_deflect_effect,(v_deflect_effect->>''amount'')::integer,\n          lower(v_deflect_effect->>''damage_type''),coalesce((v_deflect_effect #>> ''{missile_context,magical}'')::boolean,false),\n          nullif(v_deflect_effect #>> ''{missile_context,weapon_name}'',''''),v_deflect_effect #>> ''{missile_context,missile_name}'',\n          v_deflect_catchable,(v_deflect_hands_used<2 AND NOT v_deflect_two_handed),p_expected_revision);\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window_id,\n          ''target_actor_id'',v_deflect_target.actor_id,\n          ''damage_held'',(v_deflect_effect->>''amount'')::integer,\n          ''missile_name'',v_deflect_effect #>> ''{missile_context,missile_name}'',\n          ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n            ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n      END IF;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PREFLIGHT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_combat_effects$;

-- Extend and patch the player S-02 weapon receipt owner without replacing newer
-- Extra Attack, Flurry, Sneak Attack, ammunition, and resource synchronization logic.
DO $patch_s02_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );

  v_old:='  v_new_ki_state jsonb;';
  v_new:=v_old||E'\n  v_deflect_triggered boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_free_hand boolean:=false;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_reaction_available boolean:=false;\n  v_deflect_monk_level integer:=0;\n  v_deflect_window_id uuid;\n  v_deflect_revision bigint;\n  v_deflect_pending jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT FOUND OR v_encounter.status<>''active''\n     OR v_encounter.created_by IS NULL THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_S02_ATTACK_ENCOUNTER_NOT_ACTIVE'');\n  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (SELECT 1 FROM gm_combat.deflect_missile_windows_2014 w\n      WHERE w.room_id=p_room_id AND w.encounter_id=p_encounter_id\n        AND w.status IN (''pending'',''deflected'',''caught'')\n        AND w.attack_receipt_id IS DISTINCT FROM p_receipt_id) THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'');\n  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF coalesce((v_attack->>''sneak_attack_applied'')::boolean,false) THEN';
  v_new:=E'  -- S-02 receipts contain only weapon attacks. A positive normal range therefore\n  -- identifies a ranged weapon attack (including a thrown weapon), not a spell attack.\n  IF v_hit AND NOT v_monk_flurry\n     AND coalesce(v_attack->>''range_normal_ft'','''') ~ ''^[1-9][0-9]*$''\n     AND v_target.actor_type=''player''\n     AND translate(lower(coalesce(v_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n     AND coalesce(v_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n     AND (v_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n     AND v_target.hit_points>0\n     AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n       WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n         IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n    SELECT reaction_available INTO v_deflect_reaction_available\n      FROM gm_combat.combatant_reaction_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_target.actor_id FOR UPDATE;\n    IF coalesce(v_deflect_reaction_available,false) THEN\n      v_deflect_monk_level:=(v_target.sheet_snapshot->>''level'')::integer;\n      v_deflect_catchable:=\n        (coalesce((v_attack->>''ammunition_required'')::boolean,false)\n          AND nullif(v_attack->>''ammunition_name'','''') IS NOT NULL)\n        OR coalesce((v_attack->>''thrown_attack'')::boolean,false)\n        OR lower(coalesce(v_attack->>''weapon_name'','''')) IN\n          (''dagger'',''hançer'',''handaxe'',''el baltası'',''light hammer'',''hafif çekiç'',\n           ''dart'',''ok'',''arrow'',''javelin'',''mızrak'',''spear'',''trident'',''üç dişli mızrak'',''net'',''ağ'');\n      IF jsonb_typeof(v_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n        SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n          INTO v_deflect_hands_used,v_deflect_two_handed\n          FROM jsonb_array_elements(v_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n      END IF;\n      v_deflect_free_hand:=(v_deflect_hands_used<2 AND NOT v_deflect_two_handed);\n      v_deflect_triggered:=true;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_TRIGGER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,';
  v_new:='    ''amount'',CASE WHEN v_hit AND NOT v_deflect_triggered THEN v_damage ELSE 0 END,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_HOLD_DAMAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  UPDATE gm_s02.receipts\n     SET v5_combat_applied_at=clock_timestamp(),\n         v5_combat_operation_id=p_operation_id,\n         v5_combat_apply_result=v_result\n   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;';
  v_new:=E'  IF v_deflect_triggered THEN\n    SELECT revision INTO v_deflect_revision FROM gm_combat.encounters\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;\n    v_deflect_window_id:=gen_random_uuid();\n    INSERT INTO gm_combat.deflect_missile_windows_2014(\n      window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n      attack_receipt_id,incoming_damage,damage_type,magical,weapon_name,missile_name,\n      catchable,free_hand_available,expected_revision\n    ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_target.actor_id,p_member_id::text,\n      ''s02_attack'',p_receipt_id,v_damage,v_damage_type,v_magical,\n      coalesce(v_attack->>''weapon_name'',''Menzilli silah''),\n      coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      v_deflect_catchable,v_deflect_free_hand,v_deflect_revision);\n    v_deflect_pending:=jsonb_build_object(\n      ''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n      ''receipt_id'',p_receipt_id,''window_id'',v_deflect_window_id,\n      ''attack_outcome'',''hit'',''attack_result'',v_attack,\n      ''damage_held'',v_damage,''target_actor_id'',v_target.actor_id,\n      ''target_name'',v_target.display_name,\n      ''missile_name'',coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n        ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n    UPDATE gm_s02.receipts\n       SET v5_combat_applied_at=clock_timestamp(),\n           v5_combat_operation_id=p_operation_id,\n           v5_combat_apply_result=v_deflect_pending\n     WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;\n    RETURN v_deflect_pending;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_attack$;

CREATE OR REPLACE FUNCTION public.s02_get_pending_deflect_missiles_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_targets jsonb:='[]'::jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status IN ('pending','deflected','caught')
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',actor_id,'name',display_name,'actor_type',actor_type,
      'armor_class',armor_class
    ) ORDER BY display_name),'[]'::jsonb)
    INTO v_targets
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id<>v_member::text AND hit_points>0;
  RETURN jsonb_build_object(
    'status',v_window.status,'window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),
      CASE WHEN v_window.attacker_actor_id LIKE 'gm:%' THEN 'Oyun Yöneticisi'
           ELSE 'Saldıran yaratık' END),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'weapon_name',v_window.weapon_name,'missile_name',v_window.missile_name,
    'catchable',v_window.catchable AND v_window.free_hand_available,
    'free_hand_available',v_window.free_hand_available,
    'reduction_roll',v_window.reduction_roll,'reduction_total',v_window.reduction_total,
    'damage_after_reduction',v_window.damage_after_reduction,
    'caught',v_window.caught,'result',v_window.result,
    'throw_targets',v_targets
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) TO authenticated;


CREATE OR REPLACE FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_attacker_size integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_attacker_token_count integer;
  v_hostile record;
  v_hostile_size integer;
  v_gap_x integer;
  v_gap_y integer;
BEGIN
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;
  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  IF NOT FOUND OR v_attacker.hit_points<=0 OR v_attacker.actor_type<>'player' THEN
    RETURN false;
  END IF;
  SELECT count(*),min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_attacker_token_count,v_attacker_x,v_attacker_y,v_attacker_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_attacker_actor_id;
  IF v_attacker_token_count<>1 OR v_attacker_x IS NULL OR v_attacker_y IS NULL
     OR lower(coalesce(v_attacker_token->>'kind',''))<>'pc' THEN
    RETURN false;
  END IF;
  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_attacker.sheet_snapshot);
  IF v_attacker_size IS NULL THEN RETURN false; END IF;

  FOR v_hostile IN
    SELECT c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot,
           count(*) token_count,
           min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END) token_x,
           min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END) token_y,
           min(lower(coalesce(e.value->>'kind',''))) token_kind
      FROM gm_combat.combatant_states c
      JOIN LATERAL jsonb_array_elements(v_scene.scene_json->'entities') e(value)
        ON e.value->>'actorId'=c.actor_id
     WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
       AND c.actor_id<>p_attacker_actor_id AND c.hit_points>0
       AND lower(coalesce(e.value->>'kind','')) IN ('enemy','ally','pc')
       AND c.actor_type IN ('player','npc')
     GROUP BY c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot
  LOOP
    IF v_hostile.token_count<>1 OR v_hostile.token_x IS NULL OR v_hostile.token_y IS NULL
       OR (v_hostile.actor_type='player' AND v_hostile.token_kind<>'pc')
       OR (v_hostile.actor_type='npc' AND v_hostile.token_kind='pc')
       OR v_hostile.token_kind<>'enemy' THEN
      CONTINUE;
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_hostile.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) THEN
      CONTINUE;
    END IF;
    v_hostile_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_hostile.actor_type,v_hostile.sheet_snapshot
    );
    IF v_hostile_size IS NULL THEN CONTINUE; END IF;
    v_gap_x:=greatest(0,v_attacker_x-(v_hostile.token_x+v_hostile_size-1),
      v_hostile.token_x-(v_attacker_x+v_attacker_size-1));
    v_gap_y:=greatest(0,v_attacker_y-(v_hostile.token_y+v_hostile_size-1),
      v_hostile.token_y-(v_attacker_y+v_attacker_size-1));
    IF greatest(v_gap_x,v_gap_y)*5<=5
       AND gm_scene.combatant_can_see_actor_2014(
         p_room_id,p_encounter_id,v_hostile.actor_id,p_attacker_actor_id
       ) THEN
      RETURN true;
    END IF;
  END LOOP;
  RETURN false;
END;
$fn$;
ALTER FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_resolve_deflect_missiles_2014(
  p_code text,
  p_invite text,
  p_window_id uuid,
  p_decision text,
  p_throw_target_actor_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_monk gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_character jsonb;
  v_new_ki_state jsonb;
  v_ki_remaining integer;
  v_level integer;
  v_dex integer;
  v_dex_mod integer;
  v_prof integer;
  v_reduction_roll integer;
  v_reduction integer;
  v_damage_after integer;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_status text;
  v_old_role text;
  v_old_deflect_window_id text;
  v_command_id uuid;
  v_operation_id uuid;
  v_request_id uuid;
  v_key text;
  v_digest text;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_count integer;
  v_to_count integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_from_size integer;
  v_to_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_cover jsonb;
  v_target_ac integer;
  v_disadvantage boolean:=false;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_dice_sides integer;
  v_dice_count integer;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_sum integer:=0;
  v_attack_bonus integer;
  v_attack_total integer;
  v_hit boolean:=false;
  v_critical boolean:=false;
  v_i integer;
  v_damage integer:=0;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('deflect','pass','catch','drop','throw') THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','DEFLECT_MISSILES_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_monk FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_monk.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_MONK_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_monk.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[3-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_PLAYER_BINDING_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 3 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_LEVEL_INVALID');
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_monk.conditions,'[]'::jsonb)) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
      IN ('incapacitated','unconscious','paralyzed','petrified','stunned')) THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_INCAPACITATED');
  END IF;

  IF p_decision IN ('deflect','pass') THEN
    IF v_window.status<>'pending' THEN
      IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
        RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
      END IF;
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_WINDOW_ALREADY_RESOLVED');
    END IF;
    IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_REVISION_CHANGED');
    END IF;
    IF p_decision='deflect' THEN
      SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text FOR UPDATE;
      IF NOT FOUND OR NOT v_reaction.reaction_available THEN
        RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_REACTION_UNAVAILABLE');
      END IF;
      v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
        nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
      v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
      v_reduction_roll:=1+floor(random()*10)::integer;
      v_reduction:=greatest(0,v_reduction_roll+v_dex_mod+v_level);
      v_damage_after:=greatest(0,v_window.incoming_damage-v_reduction);
    ELSE
      v_reduction_roll:=0;v_reduction:=0;v_damage_after:=v_window.incoming_damage;
    END IF;

    IF v_window.source_kind='s02_attack' THEN
      v_effect:=jsonb_build_object(
        'type','damage','target_actor_id',v_window.target_actor_id,
        'source_actor_id',v_window.attacker_actor_id,
        'amount',v_damage_after,'damage_type',v_window.damage_type,
        'magical',v_window.magical
      );
    ELSE
      v_effect:=(coalesce(v_window.source_effect,'{}'::jsonb) - 'missile_context')
        ||jsonb_build_object(
          'amount',v_damage_after,
          'magical',coalesce((v_window.source_effect #>> '{missile_context,magical}')::boolean,false)
        );
    END IF;
    v_effects:=jsonb_build_array(v_effect);
    v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
    v_key:='deflect-missiles:'||p_window_id::text||':damage';
    v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
    v_old_role:=current_setting('request.jwt.claim.role',true);
    PERFORM set_config('request.jwt.claim.role','service_role',true);
    v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
    PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
    v_result:=public.gm_v5_apply_combat_effects_v1(
      v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
      v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
      v_key,v_digest,v_effects
    );
    PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
    PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
    IF v_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_result;
    END IF;
    IF p_decision='deflect' THEN
      UPDATE gm_combat.combatant_reaction_states
         SET reaction_available=false,last_spent_at=clock_timestamp(),
             revision=revision+1,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text AND reaction_available=true;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_REACTION_ATOMIC_SPEND_FAILED'; END IF;
    END IF;

    v_status:=CASE WHEN p_decision='pass' THEN 'passed'
      WHEN v_damage_after=0 AND v_window.catchable AND v_window.free_hand_available THEN 'deflected'
      ELSE 'resolved' END;
    v_result:=jsonb_build_object(
      'decision',p_decision,'reduction_roll',v_reduction_roll,
      'reduction_total',v_reduction,'incoming_damage',v_window.incoming_damage,
      'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
      'reaction_spent',p_decision='deflect',
      'catch_available',v_status='deflected',
      'missile_name',v_window.missile_name,
      'combat_result',v_result,
      'resulting_revision',v_result->'resulting_revision'
    );
    IF v_window.source_kind='s02_attack' THEN
      UPDATE gm_s02.receipts
         SET v5_combat_apply_result=jsonb_build_object(
           'contract_version','GM_OWNER_RESULT_V1','status','committed',
           'receipt_id',v_window.attack_receipt_id,
           'original_operation_id',v5_combat_operation_id,
           'attack_outcome','hit','attack_result',result,
           'combat_result',v_result->'combat_result',
           'deflect_missiles',v_result,
           'resulting_revision',v_result->'resulting_revision',
           'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
             'action','query_operation','retry_after_ms',0)
         )
       WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
         AND v5_combat_operation_id IS NOT NULL;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status=v_status,last_decision=p_decision,
           reduction_roll=v_reduction_roll,reduction_total=v_reduction,
           damage_after_reduction=v_damage_after,result=v_result,
           expected_revision=coalesce((v_result->>'resulting_revision')::bigint,v_encounter.revision),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
  END IF;

  IF p_decision IN ('catch','drop') THEN
    IF v_window.status<>'deflected' OR v_window.damage_after_reduction<>0
       OR NOT v_window.catchable OR NOT v_window.free_hand_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_CATCH_NOT_AVAILABLE');
    END IF;
    IF p_decision='catch' THEN
      UPDATE gm_combat.deflect_missile_windows_2014
         SET status='caught',caught=true,last_decision='catch',
             result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',true),
             updated_at=clock_timestamp()
       WHERE window_id=p_window_id;
      RETURN jsonb_build_object('status','caught','window_id',p_window_id,
        'missile_name',v_window.missile_name);
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status='resolved',last_decision='drop',
           result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',false),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status','resolved','window_id',p_window_id,'caught',false);
  END IF;

  -- The caught missile may be thrown as part of the same reaction. Range,
  -- target AC, cover, DEX/proficiency, attack roll, Ki and damage are server-owned.
  IF v_window.status<>'caught' OR NOT v_window.caught
     OR nullif(btrim(coalesce(p_throw_target_actor_id,'')),'') IS NULL
     OR p_throw_target_actor_id=v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_NOT_AVAILABLE');
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=p_throw_target_actor_id FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TARGET_INVALID');
  END IF;
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_window.encounter_id::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_GRID_REQUIRED');
  END IF;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_from_count,v_from_x,v_from_y,v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_to_count,v_to_x,v_to_y,v_to_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_throw_target_actor_id;
  IF coalesce(v_from_count,0)<>1 OR coalesce(v_to_count,0)<>1
     OR v_from_x IS NULL OR v_from_y IS NULL OR v_to_x IS NULL OR v_to_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_NOT_MAPPED');
  END IF;
  IF (v_monk.actor_type='player' AND lower(coalesce(v_from_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='player' AND lower(coalesce(v_to_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='npc' AND lower(coalesce(v_to_token->>'kind',''))='pc') THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_KIND_INVALID');
  END IF;
  v_from_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_monk.sheet_snapshot);
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_ACTOR_SIZE_UNKNOWN');
  END IF;
  v_gap_x:=greatest(0,v_from_x-(v_to_x+v_to_size-1),v_to_x-(v_from_x+v_from_size-1));
  v_gap_y:=greatest(0,v_from_y-(v_to_y+v_to_size-1),v_to_y-(v_from_y+v_from_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_OUT_OF_RANGE',
      'distance_ft',v_distance_ft,'normal_range_ft',20,'long_range_ft',60);
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room.id,v_window.encounter_id,v_member::text,p_throw_target_actor_id
  );
  IF v_cover->>'cover_level'='total' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOTAL_COVER');
  END IF;
  v_disadvantage:=v_distance_ft>20 OR gm_scene.dodge_attack_disadvantage_2014(
    v_room.id,v_window.encounter_id,p_throw_target_actor_id,v_member::text
  ) OR gm_scene.ranged_attack_close_hostile_disadvantage_2014(
    v_room.id,v_window.encounter_id,v_member::text
  );
  v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
    nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
  v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
  v_prof:=2+floor((v_level-1)::numeric/4)::integer;
  v_attack_bonus:=v_dex_mod+v_prof;
  v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_disadvantage THEN 1+floor(random()*20)::integer ELSE NULL END;
  v_natural:=CASE WHEN v_natural_b IS NULL THEN v_natural_a ELSE least(v_natural_a,v_natural_b) END;
  v_attack_total:=v_natural+v_dex_mod+v_prof;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice_sides:=CASE WHEN v_level>=17 THEN 10 WHEN v_level>=11 THEN 8
    WHEN v_level>=5 THEN 6 ELSE 4 END;
  v_dice_count:=CASE WHEN v_critical THEN 2 ELSE 1 END;
  IF v_hit THEN
    FOR v_i IN 1..v_dice_count LOOP
      v_reduction_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_reduction_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_reduction_roll);
    END LOOP;
    v_damage:=greatest(0,v_damage_sum+v_dex_mod);
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_NO_KI');
  END IF;
  v_ki_remaining:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_CHARACTER_MISSING'; END IF;
  v_new_ki_state:=jsonb_build_object('max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_SYNC_FAILED'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
      coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_APPROVED_SHEET_SYNC_FAILED'; END IF;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
      coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
      jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
        'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','damage','target_actor_id',p_throw_target_actor_id,
    'source_actor_id',v_member::text,'amount',v_damage,
    'damage_type',v_window.damage_type,'magical',v_window.magical
  ));
  v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
  v_key:='deflect-missiles:'||p_window_id::text||':throw';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||p_throw_target_actor_id,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
  PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBAT_APPLY_FAILED: %',v_result->>'error_code';
  END IF;
  v_result:=jsonb_build_object(
    'missile_name',v_window.missile_name,'target_actor_id',p_throw_target_actor_id,
    'attack_d20',CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END,
    'attack_total',v_attack_total,'attack_bonus',v_dex_mod+v_prof,
    'target_ac',v_target_ac,'distance_ft',v_distance_ft,
    'normal_range_ft',20,'long_range_ft',60,
    'disadvantage',v_disadvantage,'critical',v_critical,'hit',v_hit,
    'damage_dice_sides',v_dice_sides,'damage_dice',v_damage_dice,
    'damage',v_damage,'damage_type',v_window.damage_type,
    'ki_spent',1,'ki_remaining',v_ki_remaining,
    'combat_result',v_result
  );
  UPDATE gm_combat.deflect_missile_windows_2014
     SET status='thrown',last_decision='throw',result=coalesce(result,'{}'::jsonb)||jsonb_build_object('throw_result',v_result),
         updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status','thrown','window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) TO authenticated;

DO $patch_deflect_idempotency$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)'::regprocedure
  );
  v_old:=E'  IF p_decision IN (''deflect'',''pass'') THEN';
  v_new:=E'  IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL AND (\n'
    ||E'       (p_decision=''deflect'' AND v_window.status IN (''deflected'',''resolved''))\n'
    ||E'       OR (p_decision=''pass'' AND v_window.status=''passed'')\n'
    ||E'       OR (p_decision=''catch'' AND v_window.status=''caught'')\n'
    ||E'       OR (p_decision=''drop'' AND v_window.status=''resolved'')\n'
    ||E'       OR (p_decision=''throw'' AND v_window.status=''thrown'')) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''duplicate'',''window_id'',p_window_id,\n'
    ||E'      ''stage'',v_window.status,''result'',v_window.result);\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_IDEMPOTENCY_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_deflect_idempotency$;

NOTIFY pgrst,'reload schema';
COMMIT;
' THEN\n        RAISE EXCEPTION ''DEFLECT_MISSILES_ATTACK_DAMAGE_DIE_INVALID'';\n      END IF;\n      IF jsonb_typeof(v_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n        SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n          INTO v_deflect_hands_used,v_deflect_two_handed\n          FROM jsonb_array_elements(v_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n      END IF;\n      v_deflect_free_hand:=(v_deflect_hands_used<2 AND NOT v_deflect_two_handed);\n      v_deflect_triggered:=true;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_TRIGGER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,';
  v_new:='    ''amount'',CASE WHEN v_hit AND NOT v_deflect_triggered THEN v_damage ELSE 0 END,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_HOLD_DAMAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  UPDATE gm_s02.receipts\n     SET v5_combat_applied_at=clock_timestamp(),\n         v5_combat_operation_id=p_operation_id,\n         v5_combat_apply_result=v_result\n   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;';
  v_new:=E'  IF v_deflect_triggered THEN\n    SELECT revision INTO v_deflect_revision FROM gm_combat.encounters\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;\n    v_deflect_window_id:=gen_random_uuid();\n    INSERT INTO gm_combat.deflect_missile_windows_2014(\n      window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n      attack_receipt_id,incoming_damage,damage_type,magical,weapon_name,missile_name,\n      catchable,free_hand_available,expected_revision\n    ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_target.actor_id,p_member_id::text,\n      ''s02_attack'',p_receipt_id,v_damage,v_damage_type,v_magical,\n      coalesce(v_attack->>''weapon_name'',''Menzilli silah''),\n      coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      v_deflect_catchable,v_deflect_free_hand,v_deflect_revision);\n    v_deflect_pending:=jsonb_build_object(\n      ''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n      ''receipt_id'',p_receipt_id,''window_id'',v_deflect_window_id,\n      ''attack_outcome'',''hit'',''attack_result'',v_attack,\n      ''damage_held'',v_damage,''target_actor_id'',v_target.actor_id,\n      ''target_name'',v_target.display_name,\n      ''missile_name'',coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n        ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n    UPDATE gm_s02.receipts\n       SET v5_combat_applied_at=clock_timestamp(),\n           v5_combat_operation_id=p_operation_id,\n           v5_combat_apply_result=v_deflect_pending\n     WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;\n    RETURN v_deflect_pending;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_attack$;

CREATE OR REPLACE FUNCTION public.s02_get_pending_deflect_missiles_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_targets jsonb:='[]'::jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status IN ('pending','deflected','caught')
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',actor_id,'name',display_name,'actor_type',actor_type,
      'armor_class',armor_class
    ) ORDER BY display_name),'[]'::jsonb)
    INTO v_targets
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id<>v_member::text AND hit_points>0;
  RETURN jsonb_build_object(
    'status',v_window.status,'window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),
      CASE WHEN v_window.attacker_actor_id LIKE 'gm:%' THEN 'Oyun Yöneticisi'
           ELSE 'Saldıran yaratık' END),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'weapon_name',v_window.weapon_name,'missile_name',v_window.missile_name,
    'catchable',v_window.catchable AND v_window.free_hand_available,
    'free_hand_available',v_window.free_hand_available,
    'reduction_roll',v_window.reduction_roll,'reduction_total',v_window.reduction_total,
    'damage_after_reduction',v_window.damage_after_reduction,
    'caught',v_window.caught,'result',v_window.result,
    'throw_targets',v_targets
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) TO authenticated;


CREATE OR REPLACE FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_attacker_size integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_attacker_token_count integer;
  v_hostile record;
  v_hostile_size integer;
  v_gap_x integer;
  v_gap_y integer;
BEGIN
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;
  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  IF NOT FOUND OR v_attacker.hit_points<=0 OR v_attacker.actor_type<>'player' THEN
    RETURN false;
  END IF;
  SELECT count(*),min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_attacker_token_count,v_attacker_x,v_attacker_y,v_attacker_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_attacker_actor_id;
  IF v_attacker_token_count<>1 OR v_attacker_x IS NULL OR v_attacker_y IS NULL
     OR lower(coalesce(v_attacker_token->>'kind',''))<>'pc' THEN
    RETURN false;
  END IF;
  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_attacker.sheet_snapshot);
  IF v_attacker_size IS NULL THEN RETURN false; END IF;

  FOR v_hostile IN
    SELECT c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot,
           count(*) token_count,
           min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END) token_x,
           min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END) token_y,
           min(lower(coalesce(e.value->>'kind',''))) token_kind
      FROM gm_combat.combatant_states c
      JOIN LATERAL jsonb_array_elements(v_scene.scene_json->'entities') e(value)
        ON e.value->>'actorId'=c.actor_id
     WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
       AND c.actor_id<>p_attacker_actor_id AND c.hit_points>0
       AND lower(coalesce(e.value->>'kind','')) IN ('enemy','ally','pc')
       AND c.actor_type IN ('player','npc')
     GROUP BY c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot
  LOOP
    IF v_hostile.token_count<>1 OR v_hostile.token_x IS NULL OR v_hostile.token_y IS NULL
       OR (v_hostile.actor_type='player' AND v_hostile.token_kind<>'pc')
       OR (v_hostile.actor_type='npc' AND v_hostile.token_kind='pc')
       OR v_hostile.token_kind<>'enemy' THEN
      CONTINUE;
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_hostile.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) THEN
      CONTINUE;
    END IF;
    v_hostile_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_hostile.actor_type,v_hostile.sheet_snapshot
    );
    IF v_hostile_size IS NULL THEN CONTINUE; END IF;
    v_gap_x:=greatest(0,v_attacker_x-(v_hostile.token_x+v_hostile_size-1),
      v_hostile.token_x-(v_attacker_x+v_attacker_size-1));
    v_gap_y:=greatest(0,v_attacker_y-(v_hostile.token_y+v_hostile_size-1),
      v_hostile.token_y-(v_attacker_y+v_attacker_size-1));
    IF greatest(v_gap_x,v_gap_y)*5<=5
       AND gm_scene.combatant_can_see_actor_2014(
         p_room_id,p_encounter_id,v_hostile.actor_id,p_attacker_actor_id
       ) THEN
      RETURN true;
    END IF;
  END LOOP;
  RETURN false;
END;
$fn$;
ALTER FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_resolve_deflect_missiles_2014(
  p_code text,
  p_invite text,
  p_window_id uuid,
  p_decision text,
  p_throw_target_actor_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_monk gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_character jsonb;
  v_new_ki_state jsonb;
  v_ki_remaining integer;
  v_level integer;
  v_dex integer;
  v_dex_mod integer;
  v_prof integer;
  v_reduction_roll integer;
  v_reduction integer;
  v_damage_after integer;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_status text;
  v_old_role text;
  v_old_deflect_window_id text;
  v_command_id uuid;
  v_operation_id uuid;
  v_request_id uuid;
  v_key text;
  v_digest text;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_count integer;
  v_to_count integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_from_size integer;
  v_to_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_cover jsonb;
  v_target_ac integer;
  v_disadvantage boolean:=false;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_dice_sides integer;
  v_dice_count integer;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_sum integer:=0;
  v_attack_bonus integer;
  v_attack_total integer;
  v_hit boolean:=false;
  v_critical boolean:=false;
  v_i integer;
  v_damage integer:=0;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('deflect','pass','catch','drop','throw') THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','DEFLECT_MISSILES_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_monk FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_monk.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_MONK_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_monk.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[3-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_PLAYER_BINDING_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 3 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_LEVEL_INVALID');
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_monk.conditions,'[]'::jsonb)) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
      IN ('incapacitated','unconscious','paralyzed','petrified','stunned')) THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_INCAPACITATED');
  END IF;

  IF p_decision IN ('deflect','pass') THEN
    IF v_window.status<>'pending' THEN
      IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
        RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
      END IF;
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_WINDOW_ALREADY_RESOLVED');
    END IF;
    IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_REVISION_CHANGED');
    END IF;
    IF p_decision='deflect' THEN
      SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text FOR UPDATE;
      IF NOT FOUND OR NOT v_reaction.reaction_available THEN
        RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_REACTION_UNAVAILABLE');
      END IF;
      v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
        nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
      v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
      v_reduction_roll:=1+floor(random()*10)::integer;
      v_reduction:=greatest(0,v_reduction_roll+v_dex_mod+v_level);
      v_damage_after:=greatest(0,v_window.incoming_damage-v_reduction);
    ELSE
      v_reduction_roll:=0;v_reduction:=0;v_damage_after:=v_window.incoming_damage;
    END IF;

    IF v_window.source_kind='s02_attack' THEN
      v_effect:=jsonb_build_object(
        'type','damage','target_actor_id',v_window.target_actor_id,
        'source_actor_id',v_window.attacker_actor_id,
        'amount',v_damage_after,'damage_type',v_window.damage_type,
        'magical',v_window.magical
      );
    ELSE
      v_effect:=(coalesce(v_window.source_effect,'{}'::jsonb) - 'missile_context')
        ||jsonb_build_object(
          'amount',v_damage_after,
          'magical',coalesce((v_window.source_effect #>> '{missile_context,magical}')::boolean,false)
        );
    END IF;
    v_effects:=jsonb_build_array(v_effect);
    v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
    v_key:='deflect-missiles:'||p_window_id::text||':damage';
    v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
    v_old_role:=current_setting('request.jwt.claim.role',true);
    PERFORM set_config('request.jwt.claim.role','service_role',true);
    v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
    PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
    v_result:=public.gm_v5_apply_combat_effects_v1(
      v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
      v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
      v_key,v_digest,v_effects
    );
    PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
    PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
    IF v_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_result;
    END IF;
    IF p_decision='deflect' THEN
      UPDATE gm_combat.combatant_reaction_states
         SET reaction_available=false,last_spent_at=clock_timestamp(),
             revision=revision+1,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text AND reaction_available=true;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_REACTION_ATOMIC_SPEND_FAILED'; END IF;
    END IF;

    v_status:=CASE WHEN p_decision='pass' THEN 'passed'
      WHEN v_damage_after=0 AND v_window.catchable AND v_window.free_hand_available THEN 'deflected'
      ELSE 'resolved' END;
    v_result:=jsonb_build_object(
      'decision',p_decision,'reduction_roll',v_reduction_roll,
      'reduction_total',v_reduction,'incoming_damage',v_window.incoming_damage,
      'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
      'reaction_spent',p_decision='deflect',
      'catch_available',v_status='deflected',
      'missile_name',v_window.missile_name,
      'combat_result',v_result,
      'resulting_revision',v_result->'resulting_revision'
    );
    IF v_window.source_kind='s02_attack' THEN
      UPDATE gm_s02.receipts
         SET v5_combat_apply_result=jsonb_build_object(
           'contract_version','GM_OWNER_RESULT_V1','status','committed',
           'receipt_id',v_window.attack_receipt_id,
           'original_operation_id',v5_combat_operation_id,
           'attack_outcome','hit','attack_result',result,
           'combat_result',v_result->'combat_result',
           'deflect_missiles',v_result,
           'resulting_revision',v_result->'resulting_revision',
           'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
             'action','query_operation','retry_after_ms',0)
         )
       WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
         AND v5_combat_operation_id IS NOT NULL;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status=v_status,last_decision=p_decision,
           reduction_roll=v_reduction_roll,reduction_total=v_reduction,
           damage_after_reduction=v_damage_after,result=v_result,
           expected_revision=coalesce((v_result->>'resulting_revision')::bigint,v_encounter.revision),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
  END IF;

  IF p_decision IN ('catch','drop') THEN
    IF v_window.status<>'deflected' OR v_window.damage_after_reduction<>0
       OR NOT v_window.catchable OR NOT v_window.free_hand_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_CATCH_NOT_AVAILABLE');
    END IF;
    IF p_decision='catch' THEN
      UPDATE gm_combat.deflect_missile_windows_2014
         SET status='caught',caught=true,last_decision='catch',
             result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',true),
             updated_at=clock_timestamp()
       WHERE window_id=p_window_id;
      RETURN jsonb_build_object('status','caught','window_id',p_window_id,
        'missile_name',v_window.missile_name);
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status='resolved',last_decision='drop',
           result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',false),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status','resolved','window_id',p_window_id,'caught',false);
  END IF;

  -- The caught missile may be thrown as part of the same reaction. Range,
  -- target AC, cover, DEX/proficiency, attack roll, Ki and damage are server-owned.
  IF v_window.status<>'caught' OR NOT v_window.caught
     OR nullif(btrim(coalesce(p_throw_target_actor_id,'')),'') IS NULL
     OR p_throw_target_actor_id=v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_NOT_AVAILABLE');
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=p_throw_target_actor_id FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TARGET_INVALID');
  END IF;
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_window.encounter_id::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_GRID_REQUIRED');
  END IF;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_from_count,v_from_x,v_from_y,v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_to_count,v_to_x,v_to_y,v_to_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_throw_target_actor_id;
  IF coalesce(v_from_count,0)<>1 OR coalesce(v_to_count,0)<>1
     OR v_from_x IS NULL OR v_from_y IS NULL OR v_to_x IS NULL OR v_to_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_NOT_MAPPED');
  END IF;
  IF (v_monk.actor_type='player' AND lower(coalesce(v_from_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='player' AND lower(coalesce(v_to_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='npc' AND lower(coalesce(v_to_token->>'kind',''))='pc') THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_KIND_INVALID');
  END IF;
  v_from_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_monk.sheet_snapshot);
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_ACTOR_SIZE_UNKNOWN');
  END IF;
  v_gap_x:=greatest(0,v_from_x-(v_to_x+v_to_size-1),v_to_x-(v_from_x+v_from_size-1));
  v_gap_y:=greatest(0,v_from_y-(v_to_y+v_to_size-1),v_to_y-(v_from_y+v_from_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_OUT_OF_RANGE',
      'distance_ft',v_distance_ft,'normal_range_ft',20,'long_range_ft',60);
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room.id,v_window.encounter_id,v_member::text,p_throw_target_actor_id
  );
  IF v_cover->>'cover_level'='total' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOTAL_COVER');
  END IF;
  v_disadvantage:=v_distance_ft>20 OR gm_scene.dodge_attack_disadvantage_2014(
    v_room.id,v_window.encounter_id,p_throw_target_actor_id,v_member::text
  ) OR gm_scene.ranged_attack_close_hostile_disadvantage_2014(
    v_room.id,v_window.encounter_id,v_member::text
  );
  v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
    nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
  v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
  v_prof:=2+floor((v_level-1)::numeric/4)::integer;
  v_attack_bonus:=v_dex_mod+v_prof;
  v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_disadvantage THEN 1+floor(random()*20)::integer ELSE NULL END;
  v_natural:=CASE WHEN v_natural_b IS NULL THEN v_natural_a ELSE least(v_natural_a,v_natural_b) END;
  v_attack_total:=v_natural+v_dex_mod+v_prof;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice_sides:=CASE WHEN v_level>=17 THEN 10 WHEN v_level>=11 THEN 8
    WHEN v_level>=5 THEN 6 ELSE 4 END;
  v_dice_count:=CASE WHEN v_critical THEN 2 ELSE 1 END;
  IF v_hit THEN
    FOR v_i IN 1..v_dice_count LOOP
      v_reduction_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_reduction_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_reduction_roll);
    END LOOP;
    v_damage:=greatest(0,v_damage_sum+v_dex_mod);
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_NO_KI');
  END IF;
  v_ki_remaining:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_CHARACTER_MISSING'; END IF;
  v_new_ki_state:=jsonb_build_object('max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_SYNC_FAILED'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
      coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_APPROVED_SHEET_SYNC_FAILED'; END IF;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
      coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
      jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
        'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','damage','target_actor_id',p_throw_target_actor_id,
    'source_actor_id',v_member::text,'amount',v_damage,
    'damage_type',v_window.damage_type,'magical',v_window.magical
  ));
  v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
  v_key:='deflect-missiles:'||p_window_id::text||':throw';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||p_throw_target_actor_id,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
  PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBAT_APPLY_FAILED: %',v_result->>'error_code';
  END IF;
  v_result:=jsonb_build_object(
    'missile_name',v_window.missile_name,'target_actor_id',p_throw_target_actor_id,
    'attack_d20',CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END,
    'attack_total',v_attack_total,'attack_bonus',v_dex_mod+v_prof,
    'target_ac',v_target_ac,'distance_ft',v_distance_ft,
    'normal_range_ft',20,'long_range_ft',60,
    'disadvantage',v_disadvantage,'critical',v_critical,'hit',v_hit,
    'damage_dice_sides',v_dice_sides,'damage_dice',v_damage_dice,
    'damage',v_damage,'damage_type',v_window.damage_type,
    'ki_spent',1,'ki_remaining',v_ki_remaining,
    'combat_result',v_result
  );
  UPDATE gm_combat.deflect_missile_windows_2014
     SET status='thrown',last_decision='throw',result=coalesce(result,'{}'::jsonb)||jsonb_build_object('throw_result',v_result),
         updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status','thrown','window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) TO authenticated;

DO $patch_deflect_idempotency$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)'::regprocedure
  );
  v_old:=E'  IF p_decision IN (''deflect'',''pass'') THEN';
  v_new:=E'  IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL AND (\n'
    ||E'       (p_decision=''deflect'' AND v_window.status IN (''deflected'',''resolved''))\n'
    ||E'       OR (p_decision=''pass'' AND v_window.status=''passed'')\n'
    ||E'       OR (p_decision=''catch'' AND v_window.status=''caught'')\n'
    ||E'       OR (p_decision=''drop'' AND v_window.status=''resolved'')\n'
    ||E'       OR (p_decision=''throw'' AND v_window.status=''thrown'')) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''duplicate'',''window_id'',p_window_id,\n'
    ||E'      ''stage'',v_window.status,''result'',v_window.result);\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_IDEMPOTENCY_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_deflect_idempotency$;

NOTIFY pgrst,'reload schema';
COMMIT;

  ),
  catchable boolean NOT NULL DEFAULT false,
  free_hand_available boolean NOT NULL DEFAULT false,
  expected_revision bigint NOT NULL CHECK (expected_revision >= 1),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','deflected','caught','passed','resolved','thrown')),
  reduction_roll integer CHECK (reduction_roll BETWEEN 0 AND 10),
  reduction_total integer CHECK (reduction_total >= 0),
  damage_after_reduction integer CHECK (damage_after_reduction BETWEEN 0 AND 99999),
  caught boolean NOT NULL DEFAULT false,
  last_decision text,
  result jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT deflect_missile_encounter_fk
    FOREIGN KEY (encounter_id)
    REFERENCES gm_combat.encounters(encounter_id) ON DELETE CASCADE
);

CREATE UNIQUE INDEX deflect_missile_receipt_unique_2014
  ON gm_combat.deflect_missile_windows_2014(attack_receipt_id)
  WHERE attack_receipt_id IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_effect_key_unique_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,source_idempotency_key)
  WHERE source_idempotency_key IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_one_open_window_2014
  ON gm_combat.deflect_missile_windows_2014(encounter_id)
  WHERE status IN ('pending','deflected','caught');
CREATE INDEX deflect_missile_target_pending_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,target_actor_id,status,created_at DESC);

ALTER TABLE gm_combat.deflect_missile_windows_2014 OWNER TO postgres;
ALTER TABLE gm_combat.deflect_missile_windows_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.deflect_missile_windows_2014 FROM PUBLIC,anon,authenticated,service_role;
COMMENT ON TABLE gm_combat.deflect_missile_windows_2014 IS
  'Server-owned D&D 5e 2014 Deflect Missiles reaction window. Damage is held until the target Monk resolves the reaction.';

-- Extend the generic V5 damage-owner path for explicitly identified GM/NPC ranged-weapon hits.
-- Existing untagged damage remains unchanged; generic damage is never guessed to be an attack.
DO $patch_combat_effects$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
  );

  v_old:='  v_now timestamptz := clock_timestamp();';
  v_new:=v_old||E'\n  v_deflect_effect jsonb;\n  v_deflect_target gm_combat.combatant_states%ROWTYPE;\n  v_deflect_reaction gm_combat.combatant_reaction_states%ROWTYPE;\n  v_deflect_window gm_combat.deflect_missile_windows_2014%ROWTYPE;\n  v_deflect_level integer;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_window_id uuid;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT EXISTS (SELECT 1 FROM gm_combat.combatant_states WHERE encounter_id=p_encounter_id) THEN\n    RAISE EXCEPTION ''V5_COMBATANT_STATE_NOT_SEEDED'';\n  END IF;';
  v_new:=E'  SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n   WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n     AND status IN (''pending'',''deflected'',''caught'') FOR UPDATE;\n  IF FOUND AND current_setting(''gm_combat.deflect_window_id'',true) IS DISTINCT FROM v_deflect_window.window_id::text\n     AND v_deflect_window.source_idempotency_key IS DISTINCT FROM p_idempotency_key THEN\n    RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n      ''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'',''window_id'',v_deflect_window.window_id);\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PENDING_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- GM ranged-reaction source-key replay must happen before the encounter
  -- revision guard because resolving the defender's reaction advances it.
  v_old:=E'  SELECT * INTO v_encounter FROM gm_combat.encounters\n   WHERE encounter_id=p_encounter_id AND room_id=p_room_id\n   FOR UPDATE;';
  v_new:=E'  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n'
    ||E'    SELECT value INTO v_deflect_effect FROM jsonb_array_elements(p_effects)\n'
    ||E'     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon'' LIMIT 1;\n'
    ||E'    IF v_deflect_effect IS NOT NULL THEN\n'
    ||E'      SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n'
    ||E'       WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n'
    ||E'      IF FOUND THEN\n'
    ||E'        IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n'
    ||E'           OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n'
    ||E'            ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n'
    ||E'        END IF;\n'
    ||E'        IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n'
    ||E'            ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'            ''target_actor_id'',v_deflect_window.target_actor_id,\n'
    ||E'            ''damage_held'',v_deflect_window.incoming_damage,''stage'',v_deflect_window.status);\n'
    ||E'        END IF;\n'
    ||E'        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n'
    ||E'          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'          ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n'
    ||E'      END IF;\n'
    ||E'    END IF;\n'
    ||E'  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_GM_REPLAY_EARLY_LOOKUP_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  FOR v_effect IN SELECT value FROM jsonb_array_elements(p_effects)\n  LOOP';
  v_new:=E'  -- A GM/NPC ranged-weapon hit must be tagged explicitly by the attack resolver.\n  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n    SELECT value INTO v_deflect_effect\n      FROM jsonb_array_elements(p_effects)\n     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon''\n     LIMIT 1;\n  END IF;\n  IF v_deflect_effect IS NOT NULL THEN\n    SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n     WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n    IF FOUND THEN\n      IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n         OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n          ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n      END IF;\n      IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n          ''target_actor_id'',v_deflect_window.target_actor_id,\n          ''damage_held'',v_deflect_window.incoming_damage,\n          ''stage'',v_deflect_window.status);\n      END IF;\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n        ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n        ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n    END IF;\n    IF jsonb_array_length(p_effects)<>1\n       OR coalesce(v_deflect_effect #>> ''{missile_context,missile_name}'','''')='''' THEN\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n        ''error_code'',''DEFLECT_MISSILES_ATTACK_CONTEXT_INVALID'');\n    END IF;\n    SELECT * INTO v_deflect_target FROM gm_combat.combatant_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_deflect_effect->>''target_actor_id'' FOR UPDATE;\n    IF FOUND AND v_deflect_target.actor_type=''player''\n       AND translate(lower(coalesce(v_deflect_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n       AND coalesce(v_deflect_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n       AND (v_deflect_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n       AND v_deflect_target.hit_points>0\n       AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_deflect_target.conditions,''[]''::jsonb)) c(value)\n         WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n           IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n      SELECT * INTO v_deflect_reaction FROM gm_combat.combatant_reaction_states\n       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n         AND actor_id=v_deflect_target.actor_id FOR UPDATE;\n      IF FOUND AND v_deflect_reaction.reaction_available THEN\n        v_deflect_catchable:=coalesce((v_deflect_effect #>> ''{missile_context,missile_catchable}'')::boolean,false);\n        IF jsonb_typeof(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n          SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n            INTO v_deflect_hands_used,v_deflect_two_handed\n            FROM jsonb_array_elements(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n        END IF;\n        v_deflect_window_id:=gen_random_uuid();\n        INSERT INTO gm_combat.deflect_missile_windows_2014(\n          window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n          source_idempotency_key,source_effect,incoming_damage,damage_type,magical,\n          weapon_name,missile_name,catchable,free_hand_available,expected_revision\n        ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_deflect_target.actor_id,\n          coalesce(v_deflect_effect->>''source_actor_id'',''gm:''||p_gm_user_id::text),''gm_effect'',\n          p_idempotency_key,v_deflect_effect,(v_deflect_effect->>''amount'')::integer,\n          lower(v_deflect_effect->>''damage_type''),coalesce((v_deflect_effect #>> ''{missile_context,magical}'')::boolean,false),\n          nullif(v_deflect_effect #>> ''{missile_context,weapon_name}'',''''),v_deflect_effect #>> ''{missile_context,missile_name}'',\n          v_deflect_catchable,(v_deflect_hands_used<2 AND NOT v_deflect_two_handed),p_expected_revision);\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window_id,\n          ''target_actor_id'',v_deflect_target.actor_id,\n          ''damage_held'',(v_deflect_effect->>''amount'')::integer,\n          ''missile_name'',v_deflect_effect #>> ''{missile_context,missile_name}'',\n          ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n            ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n      END IF;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PREFLIGHT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_combat_effects$;

-- Extend and patch the player S-02 weapon receipt owner without replacing newer
-- Extra Attack, Flurry, Sneak Attack, ammunition, and resource synchronization logic.
DO $patch_s02_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );

  v_old:='  v_new_ki_state jsonb;';
  v_new:=v_old||E'\n  v_deflect_triggered boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_free_hand boolean:=false;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_reaction_available boolean:=false;\n  v_deflect_monk_level integer:=0;\n  v_deflect_window_id uuid;\n  v_deflect_revision bigint;\n  v_deflect_pending jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT FOUND OR v_encounter.status<>''active''\n     OR v_encounter.created_by IS NULL THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_S02_ATTACK_ENCOUNTER_NOT_ACTIVE'');\n  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (SELECT 1 FROM gm_combat.deflect_missile_windows_2014 w\n      WHERE w.room_id=p_room_id AND w.encounter_id=p_encounter_id\n        AND w.status IN (''pending'',''deflected'',''caught'')\n        AND w.attack_receipt_id IS DISTINCT FROM p_receipt_id) THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'');\n  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF coalesce((v_attack->>''sneak_attack_applied'')::boolean,false) THEN';
  v_new:=E'  -- S-02 receipts contain only weapon attacks. A positive normal range therefore\n  -- identifies a ranged weapon attack (including a thrown weapon), not a spell attack.\n  IF v_hit AND NOT v_monk_flurry\n     AND coalesce(v_attack->>''range_normal_ft'','''') ~ ''^[1-9][0-9]*$''\n     AND v_target.actor_type=''player''\n     AND translate(lower(coalesce(v_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n     AND coalesce(v_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n     AND (v_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n     AND v_target.hit_points>0\n     AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n       WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n         IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n    SELECT reaction_available INTO v_deflect_reaction_available\n      FROM gm_combat.combatant_reaction_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_target.actor_id FOR UPDATE;\n    IF coalesce(v_deflect_reaction_available,false) THEN\n      v_deflect_monk_level:=(v_target.sheet_snapshot->>''level'')::integer;\n      v_deflect_catchable:=\n        (coalesce((v_attack->>''ammunition_required'')::boolean,false)\n          AND nullif(v_attack->>''ammunition_name'','''') IS NOT NULL)\n        OR coalesce((v_attack->>''thrown_attack'')::boolean,false)\n        OR lower(coalesce(v_attack->>''weapon_name'','''')) IN\n          (''dagger'',''hançer'',''handaxe'',''el baltası'',''light hammer'',''hafif çekiç'',\n           ''dart'',''ok'',''arrow'',''javelin'',''mızrak'',''spear'',''trident'',''üç dişli mızrak'',''net'',''ağ'');\n      IF jsonb_typeof(v_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n        SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n          INTO v_deflect_hands_used,v_deflect_two_handed\n          FROM jsonb_array_elements(v_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n      END IF;\n      v_deflect_free_hand:=(v_deflect_hands_used<2 AND NOT v_deflect_two_handed);\n      v_deflect_triggered:=true;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_TRIGGER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,';
  v_new:='    ''amount'',CASE WHEN v_hit AND NOT v_deflect_triggered THEN v_damage ELSE 0 END,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_HOLD_DAMAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  UPDATE gm_s02.receipts\n     SET v5_combat_applied_at=clock_timestamp(),\n         v5_combat_operation_id=p_operation_id,\n         v5_combat_apply_result=v_result\n   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;';
  v_new:=E'  IF v_deflect_triggered THEN\n    SELECT revision INTO v_deflect_revision FROM gm_combat.encounters\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;\n    v_deflect_window_id:=gen_random_uuid();\n    INSERT INTO gm_combat.deflect_missile_windows_2014(\n      window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n      attack_receipt_id,incoming_damage,damage_type,magical,weapon_name,missile_name,\n      catchable,free_hand_available,expected_revision\n    ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_target.actor_id,p_member_id::text,\n      ''s02_attack'',p_receipt_id,v_damage,v_damage_type,v_magical,\n      coalesce(v_attack->>''weapon_name'',''Menzilli silah''),\n      coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      v_deflect_catchable,v_deflect_free_hand,v_deflect_revision);\n    v_deflect_pending:=jsonb_build_object(\n      ''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n      ''receipt_id'',p_receipt_id,''window_id'',v_deflect_window_id,\n      ''attack_outcome'',''hit'',''attack_result'',v_attack,\n      ''damage_held'',v_damage,''target_actor_id'',v_target.actor_id,\n      ''target_name'',v_target.display_name,\n      ''missile_name'',coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n        ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n    UPDATE gm_s02.receipts\n       SET v5_combat_applied_at=clock_timestamp(),\n           v5_combat_operation_id=p_operation_id,\n           v5_combat_apply_result=v_deflect_pending\n     WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;\n    RETURN v_deflect_pending;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_attack$;

CREATE OR REPLACE FUNCTION public.s02_get_pending_deflect_missiles_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_targets jsonb:='[]'::jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status IN ('pending','deflected','caught')
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',actor_id,'name',display_name,'actor_type',actor_type,
      'armor_class',armor_class
    ) ORDER BY display_name),'[]'::jsonb)
    INTO v_targets
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id<>v_member::text AND hit_points>0;
  RETURN jsonb_build_object(
    'status',v_window.status,'window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),
      CASE WHEN v_window.attacker_actor_id LIKE 'gm:%' THEN 'Oyun Yöneticisi'
           ELSE 'Saldıran yaratık' END),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'weapon_name',v_window.weapon_name,'missile_name',v_window.missile_name,
    'catchable',v_window.catchable AND v_window.free_hand_available,
    'free_hand_available',v_window.free_hand_available,
    'reduction_roll',v_window.reduction_roll,'reduction_total',v_window.reduction_total,
    'damage_after_reduction',v_window.damage_after_reduction,
    'caught',v_window.caught,'result',v_window.result,
    'throw_targets',v_targets
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) TO authenticated;


CREATE OR REPLACE FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_attacker_size integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_attacker_token_count integer;
  v_hostile record;
  v_hostile_size integer;
  v_gap_x integer;
  v_gap_y integer;
BEGIN
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;
  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  IF NOT FOUND OR v_attacker.hit_points<=0 OR v_attacker.actor_type<>'player' THEN
    RETURN false;
  END IF;
  SELECT count(*),min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_attacker_token_count,v_attacker_x,v_attacker_y,v_attacker_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_attacker_actor_id;
  IF v_attacker_token_count<>1 OR v_attacker_x IS NULL OR v_attacker_y IS NULL
     OR lower(coalesce(v_attacker_token->>'kind',''))<>'pc' THEN
    RETURN false;
  END IF;
  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_attacker.sheet_snapshot);
  IF v_attacker_size IS NULL THEN RETURN false; END IF;

  FOR v_hostile IN
    SELECT c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot,
           count(*) token_count,
           min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END) token_x,
           min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END) token_y,
           min(lower(coalesce(e.value->>'kind',''))) token_kind
      FROM gm_combat.combatant_states c
      JOIN LATERAL jsonb_array_elements(v_scene.scene_json->'entities') e(value)
        ON e.value->>'actorId'=c.actor_id
     WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
       AND c.actor_id<>p_attacker_actor_id AND c.hit_points>0
       AND lower(coalesce(e.value->>'kind','')) IN ('enemy','ally','pc')
       AND c.actor_type IN ('player','npc')
     GROUP BY c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot
  LOOP
    IF v_hostile.token_count<>1 OR v_hostile.token_x IS NULL OR v_hostile.token_y IS NULL
       OR (v_hostile.actor_type='player' AND v_hostile.token_kind<>'pc')
       OR (v_hostile.actor_type='npc' AND v_hostile.token_kind='pc')
       OR v_hostile.token_kind<>'enemy' THEN
      CONTINUE;
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_hostile.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) THEN
      CONTINUE;
    END IF;
    v_hostile_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_hostile.actor_type,v_hostile.sheet_snapshot
    );
    IF v_hostile_size IS NULL THEN CONTINUE; END IF;
    v_gap_x:=greatest(0,v_attacker_x-(v_hostile.token_x+v_hostile_size-1),
      v_hostile.token_x-(v_attacker_x+v_attacker_size-1));
    v_gap_y:=greatest(0,v_attacker_y-(v_hostile.token_y+v_hostile_size-1),
      v_hostile.token_y-(v_attacker_y+v_attacker_size-1));
    IF greatest(v_gap_x,v_gap_y)*5<=5
       AND gm_scene.combatant_can_see_actor_2014(
         p_room_id,p_encounter_id,v_hostile.actor_id,p_attacker_actor_id
       ) THEN
      RETURN true;
    END IF;
  END LOOP;
  RETURN false;
END;
$fn$;
ALTER FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_resolve_deflect_missiles_2014(
  p_code text,
  p_invite text,
  p_window_id uuid,
  p_decision text,
  p_throw_target_actor_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_monk gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_character jsonb;
  v_new_ki_state jsonb;
  v_ki_remaining integer;
  v_level integer;
  v_dex integer;
  v_dex_mod integer;
  v_prof integer;
  v_reduction_roll integer;
  v_reduction integer;
  v_damage_after integer;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_status text;
  v_old_role text;
  v_old_deflect_window_id text;
  v_command_id uuid;
  v_operation_id uuid;
  v_request_id uuid;
  v_key text;
  v_digest text;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_count integer;
  v_to_count integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_from_size integer;
  v_to_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_cover jsonb;
  v_target_ac integer;
  v_disadvantage boolean:=false;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_dice_sides integer;
  v_dice_count integer;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_sum integer:=0;
  v_attack_bonus integer;
  v_attack_total integer;
  v_hit boolean:=false;
  v_critical boolean:=false;
  v_i integer;
  v_damage integer:=0;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('deflect','pass','catch','drop','throw') THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','DEFLECT_MISSILES_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_monk FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_monk.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_MONK_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_monk.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[3-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_PLAYER_BINDING_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 3 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_LEVEL_INVALID');
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_monk.conditions,'[]'::jsonb)) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
      IN ('incapacitated','unconscious','paralyzed','petrified','stunned')) THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_INCAPACITATED');
  END IF;

  IF p_decision IN ('deflect','pass') THEN
    IF v_window.status<>'pending' THEN
      IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
        RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
      END IF;
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_WINDOW_ALREADY_RESOLVED');
    END IF;
    IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_REVISION_CHANGED');
    END IF;
    IF p_decision='deflect' THEN
      SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text FOR UPDATE;
      IF NOT FOUND OR NOT v_reaction.reaction_available THEN
        RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_REACTION_UNAVAILABLE');
      END IF;
      v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
        nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
      v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
      v_reduction_roll:=1+floor(random()*10)::integer;
      v_reduction:=greatest(0,v_reduction_roll+v_dex_mod+v_level);
      v_damage_after:=greatest(0,v_window.incoming_damage-v_reduction);
    ELSE
      v_reduction_roll:=0;v_reduction:=0;v_damage_after:=v_window.incoming_damage;
    END IF;

    IF v_window.source_kind='s02_attack' THEN
      v_effect:=jsonb_build_object(
        'type','damage','target_actor_id',v_window.target_actor_id,
        'source_actor_id',v_window.attacker_actor_id,
        'amount',v_damage_after,'damage_type',v_window.damage_type,
        'magical',v_window.magical
      );
    ELSE
      v_effect:=(coalesce(v_window.source_effect,'{}'::jsonb) - 'missile_context')
        ||jsonb_build_object(
          'amount',v_damage_after,
          'magical',coalesce((v_window.source_effect #>> '{missile_context,magical}')::boolean,false)
        );
    END IF;
    v_effects:=jsonb_build_array(v_effect);
    v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
    v_key:='deflect-missiles:'||p_window_id::text||':damage';
    v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
    v_old_role:=current_setting('request.jwt.claim.role',true);
    PERFORM set_config('request.jwt.claim.role','service_role',true);
    v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
    PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
    v_result:=public.gm_v5_apply_combat_effects_v1(
      v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
      v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
      v_key,v_digest,v_effects
    );
    PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
    PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
    IF v_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_result;
    END IF;
    IF p_decision='deflect' THEN
      UPDATE gm_combat.combatant_reaction_states
         SET reaction_available=false,last_spent_at=clock_timestamp(),
             revision=revision+1,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text AND reaction_available=true;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_REACTION_ATOMIC_SPEND_FAILED'; END IF;
    END IF;

    v_status:=CASE WHEN p_decision='pass' THEN 'passed'
      WHEN v_damage_after=0 AND v_window.catchable AND v_window.free_hand_available THEN 'deflected'
      ELSE 'resolved' END;
    v_result:=jsonb_build_object(
      'decision',p_decision,'reduction_roll',v_reduction_roll,
      'reduction_total',v_reduction,'incoming_damage',v_window.incoming_damage,
      'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
      'reaction_spent',p_decision='deflect',
      'catch_available',v_status='deflected',
      'missile_name',v_window.missile_name,
      'combat_result',v_result,
      'resulting_revision',v_result->'resulting_revision'
    );
    IF v_window.source_kind='s02_attack' THEN
      UPDATE gm_s02.receipts
         SET v5_combat_apply_result=jsonb_build_object(
           'contract_version','GM_OWNER_RESULT_V1','status','committed',
           'receipt_id',v_window.attack_receipt_id,
           'original_operation_id',v5_combat_operation_id,
           'attack_outcome','hit','attack_result',result,
           'combat_result',v_result->'combat_result',
           'deflect_missiles',v_result,
           'resulting_revision',v_result->'resulting_revision',
           'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
             'action','query_operation','retry_after_ms',0)
         )
       WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
         AND v5_combat_operation_id IS NOT NULL;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status=v_status,last_decision=p_decision,
           reduction_roll=v_reduction_roll,reduction_total=v_reduction,
           damage_after_reduction=v_damage_after,result=v_result,
           expected_revision=coalesce((v_result->>'resulting_revision')::bigint,v_encounter.revision),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
  END IF;

  IF p_decision IN ('catch','drop') THEN
    IF v_window.status<>'deflected' OR v_window.damage_after_reduction<>0
       OR NOT v_window.catchable OR NOT v_window.free_hand_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_CATCH_NOT_AVAILABLE');
    END IF;
    IF p_decision='catch' THEN
      UPDATE gm_combat.deflect_missile_windows_2014
         SET status='caught',caught=true,last_decision='catch',
             result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',true),
             updated_at=clock_timestamp()
       WHERE window_id=p_window_id;
      RETURN jsonb_build_object('status','caught','window_id',p_window_id,
        'missile_name',v_window.missile_name);
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status='resolved',last_decision='drop',
           result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',false),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status','resolved','window_id',p_window_id,'caught',false);
  END IF;

  -- The caught missile may be thrown as part of the same reaction. Range,
  -- target AC, cover, DEX/proficiency, attack roll, Ki and damage are server-owned.
  IF v_window.status<>'caught' OR NOT v_window.caught
     OR nullif(btrim(coalesce(p_throw_target_actor_id,'')),'') IS NULL
     OR p_throw_target_actor_id=v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_NOT_AVAILABLE');
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=p_throw_target_actor_id FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TARGET_INVALID');
  END IF;
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_window.encounter_id::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_GRID_REQUIRED');
  END IF;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_from_count,v_from_x,v_from_y,v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_to_count,v_to_x,v_to_y,v_to_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_throw_target_actor_id;
  IF coalesce(v_from_count,0)<>1 OR coalesce(v_to_count,0)<>1
     OR v_from_x IS NULL OR v_from_y IS NULL OR v_to_x IS NULL OR v_to_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_NOT_MAPPED');
  END IF;
  IF (v_monk.actor_type='player' AND lower(coalesce(v_from_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='player' AND lower(coalesce(v_to_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='npc' AND lower(coalesce(v_to_token->>'kind',''))='pc') THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_KIND_INVALID');
  END IF;
  v_from_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_monk.sheet_snapshot);
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_ACTOR_SIZE_UNKNOWN');
  END IF;
  v_gap_x:=greatest(0,v_from_x-(v_to_x+v_to_size-1),v_to_x-(v_from_x+v_from_size-1));
  v_gap_y:=greatest(0,v_from_y-(v_to_y+v_to_size-1),v_to_y-(v_from_y+v_from_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_OUT_OF_RANGE',
      'distance_ft',v_distance_ft,'normal_range_ft',20,'long_range_ft',60);
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room.id,v_window.encounter_id,v_member::text,p_throw_target_actor_id
  );
  IF v_cover->>'cover_level'='total' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOTAL_COVER');
  END IF;
  v_disadvantage:=v_distance_ft>20 OR gm_scene.dodge_attack_disadvantage_2014(
    v_room.id,v_window.encounter_id,p_throw_target_actor_id,v_member::text
  ) OR gm_scene.ranged_attack_close_hostile_disadvantage_2014(
    v_room.id,v_window.encounter_id,v_member::text
  );
  v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
    nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
  v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
  v_prof:=2+floor((v_level-1)::numeric/4)::integer;
  v_attack_bonus:=v_dex_mod+v_prof;
  v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_disadvantage THEN 1+floor(random()*20)::integer ELSE NULL END;
  v_natural:=CASE WHEN v_natural_b IS NULL THEN v_natural_a ELSE least(v_natural_a,v_natural_b) END;
  v_attack_total:=v_natural+v_dex_mod+v_prof;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice_sides:=CASE WHEN v_level>=17 THEN 10 WHEN v_level>=11 THEN 8
    WHEN v_level>=5 THEN 6 ELSE 4 END;
  v_dice_count:=CASE WHEN v_critical THEN 2 ELSE 1 END;
  IF v_hit THEN
    FOR v_i IN 1..v_dice_count LOOP
      v_reduction_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_reduction_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_reduction_roll);
    END LOOP;
    v_damage:=greatest(0,v_damage_sum+v_dex_mod);
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_NO_KI');
  END IF;
  v_ki_remaining:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_CHARACTER_MISSING'; END IF;
  v_new_ki_state:=jsonb_build_object('max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_SYNC_FAILED'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
      coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_APPROVED_SHEET_SYNC_FAILED'; END IF;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
      coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
      jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
        'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','damage','target_actor_id',p_throw_target_actor_id,
    'source_actor_id',v_member::text,'amount',v_damage,
    'damage_type',v_window.damage_type,'magical',v_window.magical
  ));
  v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
  v_key:='deflect-missiles:'||p_window_id::text||':throw';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||p_throw_target_actor_id,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
  PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBAT_APPLY_FAILED: %',v_result->>'error_code';
  END IF;
  v_result:=jsonb_build_object(
    'missile_name',v_window.missile_name,'target_actor_id',p_throw_target_actor_id,
    'attack_d20',CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END,
    'attack_total',v_attack_total,'attack_bonus',v_dex_mod+v_prof,
    'target_ac',v_target_ac,'distance_ft',v_distance_ft,
    'normal_range_ft',20,'long_range_ft',60,
    'disadvantage',v_disadvantage,'critical',v_critical,'hit',v_hit,
    'damage_dice_sides',v_dice_sides,'damage_dice',v_damage_dice,
    'damage',v_damage,'damage_type',v_window.damage_type,
    'ki_spent',1,'ki_remaining',v_ki_remaining,
    'combat_result',v_result
  );
  UPDATE gm_combat.deflect_missile_windows_2014
     SET status='thrown',last_decision='throw',result=coalesce(result,'{}'::jsonb)||jsonb_build_object('throw_result',v_result),
         updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status','thrown','window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) TO authenticated;

DO $patch_deflect_idempotency$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)'::regprocedure
  );
  v_old:=E'  IF p_decision IN (''deflect'',''pass'') THEN';
  v_new:=E'  IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL AND (\n'
    ||E'       (p_decision=''deflect'' AND v_window.status IN (''deflected'',''resolved''))\n'
    ||E'       OR (p_decision=''pass'' AND v_window.status=''passed'')\n'
    ||E'       OR (p_decision=''catch'' AND v_window.status=''caught'')\n'
    ||E'       OR (p_decision=''drop'' AND v_window.status=''resolved'')\n'
    ||E'       OR (p_decision=''throw'' AND v_window.status=''thrown'')) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''duplicate'',''window_id'',p_window_id,\n'
    ||E'      ''stage'',v_window.status,''result'',v_window.result);\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_IDEMPOTENCY_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_deflect_idempotency$;

NOTIFY pgrst,'reload schema';
COMMIT;
') THEN\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n        ''error_code'',''DEFLECT_MISSILES_ATTACK_CONTEXT_INVALID'');\n    END IF;\n    SELECT * INTO v_deflect_target FROM gm_combat.combatant_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_deflect_effect->>''target_actor_id'' FOR UPDATE;\n    IF FOUND AND v_deflect_target.actor_type=''player''\n       AND translate(lower(coalesce(v_deflect_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n       AND coalesce(v_deflect_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n       AND (v_deflect_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n       AND v_deflect_target.hit_points>0\n       AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_deflect_target.conditions,''[]''::jsonb)) c(value)\n         WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n           IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n      SELECT * INTO v_deflect_reaction FROM gm_combat.combatant_reaction_states\n       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n         AND actor_id=v_deflect_target.actor_id FOR UPDATE;\n      IF FOUND AND v_deflect_reaction.reaction_available THEN\n        v_deflect_catchable:=coalesce((v_deflect_effect #>> ''{missile_context,missile_catchable}'')::boolean,false);\n        IF jsonb_typeof(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n          SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n            INTO v_deflect_hands_used,v_deflect_two_handed\n            FROM jsonb_array_elements(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n        END IF;\n        v_deflect_window_id:=gen_random_uuid();\n        INSERT INTO gm_combat.deflect_missile_windows_2014(\n          window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n          source_idempotency_key,source_effect,incoming_damage,damage_type,magical,\n          weapon_name,missile_name,catchable,free_hand_available,expected_revision\n        ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_deflect_target.actor_id,\n          coalesce(v_deflect_effect->>''source_actor_id'',''gm:''||p_gm_user_id::text),''gm_effect'',\n          p_idempotency_key,v_deflect_effect,(v_deflect_effect->>''amount'')::integer,\n          lower(v_deflect_effect->>''damage_type''),coalesce((v_deflect_effect #>> ''{missile_context,magical}'')::boolean,false),\n          nullif(v_deflect_effect #>> ''{missile_context,weapon_name}'',''''),v_deflect_effect #>> ''{missile_context,missile_name}'',\n          v_deflect_catchable,(v_deflect_hands_used<2 AND NOT v_deflect_two_handed),p_expected_revision);\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window_id,\n          ''target_actor_id'',v_deflect_target.actor_id,\n          ''damage_held'',(v_deflect_effect->>''amount'')::integer,\n          ''missile_name'',v_deflect_effect #>> ''{missile_context,missile_name}'',\n          ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n            ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n      END IF;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PREFLIGHT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_combat_effects$;

-- Extend and patch the player S-02 weapon receipt owner without replacing newer
-- Extra Attack, Flurry, Sneak Attack, ammunition, and resource synchronization logic.
DO $patch_s02_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );

  v_old:='  v_new_ki_state jsonb;';
  v_new:=v_old||E'\n  v_deflect_triggered boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_free_hand boolean:=false;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_reaction_available boolean:=false;\n  v_deflect_monk_level integer:=0;\n  v_deflect_window_id uuid;\n  v_deflect_revision bigint;\n  v_deflect_pending jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT FOUND OR v_encounter.status<>''active''\n     OR v_encounter.created_by IS NULL THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_S02_ATTACK_ENCOUNTER_NOT_ACTIVE'');\n  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (SELECT 1 FROM gm_combat.deflect_missile_windows_2014 w\n      WHERE w.room_id=p_room_id AND w.encounter_id=p_encounter_id\n        AND w.status IN (''pending'',''deflected'',''caught'')\n        AND w.attack_receipt_id IS DISTINCT FROM p_receipt_id) THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'');\n  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF coalesce((v_attack->>''sneak_attack_applied'')::boolean,false) THEN';
  v_new:=E'  -- S-02 receipts contain only weapon attacks. A positive normal range therefore\n  -- identifies a ranged weapon attack (including a thrown weapon), not a spell attack.\n  IF v_hit AND NOT v_monk_flurry\n     AND coalesce(v_attack->>''range_normal_ft'','''') ~ ''^[1-9][0-9]*$''\n     AND v_target.actor_type=''player''\n     AND translate(lower(coalesce(v_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n     AND coalesce(v_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n     AND (v_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n     AND v_target.hit_points>0\n     AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n       WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n         IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n    SELECT reaction_available INTO v_deflect_reaction_available\n      FROM gm_combat.combatant_reaction_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_target.actor_id FOR UPDATE;\n    IF coalesce(v_deflect_reaction_available,false) THEN\n      v_deflect_monk_level:=(v_target.sheet_snapshot->>''level'')::integer;\n      v_deflect_catchable:=\n        (coalesce((v_attack->>''ammunition_required'')::boolean,false)\n          AND nullif(v_attack->>''ammunition_name'','''') IS NOT NULL)\n        OR coalesce((v_attack->>''thrown_attack'')::boolean,false)\n        OR lower(coalesce(v_attack->>''weapon_name'','''')) IN\n          (''dagger'',''hançer'',''handaxe'',''el baltası'',''light hammer'',''hafif çekiç'',\n           ''dart'',''ok'',''arrow'',''javelin'',''mızrak'',''spear'',''trident'',''üç dişli mızrak'',''net'',''ağ'');\n      IF jsonb_typeof(v_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n        SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n          INTO v_deflect_hands_used,v_deflect_two_handed\n          FROM jsonb_array_elements(v_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n      END IF;\n      v_deflect_free_hand:=(v_deflect_hands_used<2 AND NOT v_deflect_two_handed);\n      v_deflect_triggered:=true;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_TRIGGER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,';
  v_new:='    ''amount'',CASE WHEN v_hit AND NOT v_deflect_triggered THEN v_damage ELSE 0 END,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_HOLD_DAMAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  UPDATE gm_s02.receipts\n     SET v5_combat_applied_at=clock_timestamp(),\n         v5_combat_operation_id=p_operation_id,\n         v5_combat_apply_result=v_result\n   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;';
  v_new:=E'  IF v_deflect_triggered THEN\n    SELECT revision INTO v_deflect_revision FROM gm_combat.encounters\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;\n    v_deflect_window_id:=gen_random_uuid();\n    INSERT INTO gm_combat.deflect_missile_windows_2014(\n      window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n      attack_receipt_id,incoming_damage,damage_type,magical,weapon_name,missile_name,\n      catchable,free_hand_available,expected_revision\n    ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_target.actor_id,p_member_id::text,\n      ''s02_attack'',p_receipt_id,v_damage,v_damage_type,v_magical,\n      coalesce(v_attack->>''weapon_name'',''Menzilli silah''),\n      coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      v_deflect_catchable,v_deflect_free_hand,v_deflect_revision);\n    v_deflect_pending:=jsonb_build_object(\n      ''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n      ''receipt_id'',p_receipt_id,''window_id'',v_deflect_window_id,\n      ''attack_outcome'',''hit'',''attack_result'',v_attack,\n      ''damage_held'',v_damage,''target_actor_id'',v_target.actor_id,\n      ''target_name'',v_target.display_name,\n      ''missile_name'',coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n        ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n    UPDATE gm_s02.receipts\n       SET v5_combat_applied_at=clock_timestamp(),\n           v5_combat_operation_id=p_operation_id,\n           v5_combat_apply_result=v_deflect_pending\n     WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;\n    RETURN v_deflect_pending;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_attack$;

CREATE OR REPLACE FUNCTION public.s02_get_pending_deflect_missiles_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_targets jsonb:='[]'::jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status IN ('pending','deflected','caught')
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',actor_id,'name',display_name,'actor_type',actor_type,
      'armor_class',armor_class
    ) ORDER BY display_name),'[]'::jsonb)
    INTO v_targets
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id<>v_member::text AND hit_points>0;
  RETURN jsonb_build_object(
    'status',v_window.status,'window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),
      CASE WHEN v_window.attacker_actor_id LIKE 'gm:%' THEN 'Oyun Yöneticisi'
           ELSE 'Saldıran yaratık' END),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'weapon_name',v_window.weapon_name,'missile_name',v_window.missile_name,
    'catchable',v_window.catchable AND v_window.free_hand_available,
    'free_hand_available',v_window.free_hand_available,
    'reduction_roll',v_window.reduction_roll,'reduction_total',v_window.reduction_total,
    'damage_after_reduction',v_window.damage_after_reduction,
    'caught',v_window.caught,'result',v_window.result,
    'throw_targets',v_targets
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) TO authenticated;


CREATE OR REPLACE FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_attacker_size integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_attacker_token_count integer;
  v_hostile record;
  v_hostile_size integer;
  v_gap_x integer;
  v_gap_y integer;
BEGIN
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;
  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  IF NOT FOUND OR v_attacker.hit_points<=0 OR v_attacker.actor_type<>'player' THEN
    RETURN false;
  END IF;
  SELECT count(*),min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_attacker_token_count,v_attacker_x,v_attacker_y,v_attacker_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_attacker_actor_id;
  IF v_attacker_token_count<>1 OR v_attacker_x IS NULL OR v_attacker_y IS NULL
     OR lower(coalesce(v_attacker_token->>'kind',''))<>'pc' THEN
    RETURN false;
  END IF;
  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_attacker.sheet_snapshot);
  IF v_attacker_size IS NULL THEN RETURN false; END IF;

  FOR v_hostile IN
    SELECT c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot,
           count(*) token_count,
           min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END) token_x,
           min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END) token_y,
           min(lower(coalesce(e.value->>'kind',''))) token_kind
      FROM gm_combat.combatant_states c
      JOIN LATERAL jsonb_array_elements(v_scene.scene_json->'entities') e(value)
        ON e.value->>'actorId'=c.actor_id
     WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
       AND c.actor_id<>p_attacker_actor_id AND c.hit_points>0
       AND lower(coalesce(e.value->>'kind','')) IN ('enemy','ally','pc')
       AND c.actor_type IN ('player','npc')
     GROUP BY c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot
  LOOP
    IF v_hostile.token_count<>1 OR v_hostile.token_x IS NULL OR v_hostile.token_y IS NULL
       OR (v_hostile.actor_type='player' AND v_hostile.token_kind<>'pc')
       OR (v_hostile.actor_type='npc' AND v_hostile.token_kind='pc')
       OR v_hostile.token_kind<>'enemy' THEN
      CONTINUE;
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_hostile.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) THEN
      CONTINUE;
    END IF;
    v_hostile_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_hostile.actor_type,v_hostile.sheet_snapshot
    );
    IF v_hostile_size IS NULL THEN CONTINUE; END IF;
    v_gap_x:=greatest(0,v_attacker_x-(v_hostile.token_x+v_hostile_size-1),
      v_hostile.token_x-(v_attacker_x+v_attacker_size-1));
    v_gap_y:=greatest(0,v_attacker_y-(v_hostile.token_y+v_hostile_size-1),
      v_hostile.token_y-(v_attacker_y+v_attacker_size-1));
    IF greatest(v_gap_x,v_gap_y)*5<=5
       AND gm_scene.combatant_can_see_actor_2014(
         p_room_id,p_encounter_id,v_hostile.actor_id,p_attacker_actor_id
       ) THEN
      RETURN true;
    END IF;
  END LOOP;
  RETURN false;
END;
$fn$;
ALTER FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_resolve_deflect_missiles_2014(
  p_code text,
  p_invite text,
  p_window_id uuid,
  p_decision text,
  p_throw_target_actor_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_monk gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_character jsonb;
  v_new_ki_state jsonb;
  v_ki_remaining integer;
  v_level integer;
  v_dex integer;
  v_dex_mod integer;
  v_prof integer;
  v_reduction_roll integer;
  v_reduction integer;
  v_damage_after integer;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_status text;
  v_old_role text;
  v_old_deflect_window_id text;
  v_command_id uuid;
  v_operation_id uuid;
  v_request_id uuid;
  v_key text;
  v_digest text;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_count integer;
  v_to_count integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_from_size integer;
  v_to_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_cover jsonb;
  v_target_ac integer;
  v_disadvantage boolean:=false;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_dice_sides integer;
  v_dice_count integer;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_sum integer:=0;
  v_attack_bonus integer;
  v_attack_total integer;
  v_hit boolean:=false;
  v_critical boolean:=false;
  v_i integer;
  v_damage integer:=0;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('deflect','pass','catch','drop','throw') THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','DEFLECT_MISSILES_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_monk FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_monk.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_MONK_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_monk.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[3-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_PLAYER_BINDING_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 3 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_LEVEL_INVALID');
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_monk.conditions,'[]'::jsonb)) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
      IN ('incapacitated','unconscious','paralyzed','petrified','stunned')) THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_INCAPACITATED');
  END IF;

  IF p_decision IN ('deflect','pass') THEN
    IF v_window.status<>'pending' THEN
      IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
        RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
      END IF;
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_WINDOW_ALREADY_RESOLVED');
    END IF;
    IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_REVISION_CHANGED');
    END IF;
    IF p_decision='deflect' THEN
      SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text FOR UPDATE;
      IF NOT FOUND OR NOT v_reaction.reaction_available THEN
        RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_REACTION_UNAVAILABLE');
      END IF;
      v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
        nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
      v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
      v_reduction_roll:=1+floor(random()*10)::integer;
      v_reduction:=greatest(0,v_reduction_roll+v_dex_mod+v_level);
      v_damage_after:=greatest(0,v_window.incoming_damage-v_reduction);
    ELSE
      v_reduction_roll:=0;v_reduction:=0;v_damage_after:=v_window.incoming_damage;
    END IF;

    IF v_window.source_kind='s02_attack' THEN
      v_effect:=jsonb_build_object(
        'type','damage','target_actor_id',v_window.target_actor_id,
        'source_actor_id',v_window.attacker_actor_id,
        'amount',v_damage_after,'damage_type',v_window.damage_type,
        'magical',v_window.magical
      );
    ELSE
      v_effect:=(coalesce(v_window.source_effect,'{}'::jsonb) - 'missile_context')
        ||jsonb_build_object(
          'amount',v_damage_after,
          'magical',coalesce((v_window.source_effect #>> '{missile_context,magical}')::boolean,false)
        );
    END IF;
    v_effects:=jsonb_build_array(v_effect);
    v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
    v_key:='deflect-missiles:'||p_window_id::text||':damage';
    v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
    v_old_role:=current_setting('request.jwt.claim.role',true);
    PERFORM set_config('request.jwt.claim.role','service_role',true);
    v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
    PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
    v_result:=public.gm_v5_apply_combat_effects_v1(
      v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
      v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
      v_key,v_digest,v_effects
    );
    PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
    PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
    IF v_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_result;
    END IF;
    IF p_decision='deflect' THEN
      UPDATE gm_combat.combatant_reaction_states
         SET reaction_available=false,last_spent_at=clock_timestamp(),
             revision=revision+1,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text AND reaction_available=true;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_REACTION_ATOMIC_SPEND_FAILED'; END IF;
    END IF;

    v_status:=CASE WHEN p_decision='pass' THEN 'passed'
      WHEN v_damage_after=0 AND v_window.catchable AND v_window.free_hand_available THEN 'deflected'
      ELSE 'resolved' END;
    v_result:=jsonb_build_object(
      'decision',p_decision,'reduction_roll',v_reduction_roll,
      'reduction_total',v_reduction,'incoming_damage',v_window.incoming_damage,
      'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
      'reaction_spent',p_decision='deflect',
      'catch_available',v_status='deflected',
      'missile_name',v_window.missile_name,
      'combat_result',v_result,
      'resulting_revision',v_result->'resulting_revision'
    );
    IF v_window.source_kind='s02_attack' THEN
      UPDATE gm_s02.receipts
         SET v5_combat_apply_result=jsonb_build_object(
           'contract_version','GM_OWNER_RESULT_V1','status','committed',
           'receipt_id',v_window.attack_receipt_id,
           'original_operation_id',v5_combat_operation_id,
           'attack_outcome','hit','attack_result',result,
           'combat_result',v_result->'combat_result',
           'deflect_missiles',v_result,
           'resulting_revision',v_result->'resulting_revision',
           'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
             'action','query_operation','retry_after_ms',0)
         )
       WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
         AND v5_combat_operation_id IS NOT NULL;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status=v_status,last_decision=p_decision,
           reduction_roll=v_reduction_roll,reduction_total=v_reduction,
           damage_after_reduction=v_damage_after,result=v_result,
           expected_revision=coalesce((v_result->>'resulting_revision')::bigint,v_encounter.revision),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
  END IF;

  IF p_decision IN ('catch','drop') THEN
    IF v_window.status<>'deflected' OR v_window.damage_after_reduction<>0
       OR NOT v_window.catchable OR NOT v_window.free_hand_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_CATCH_NOT_AVAILABLE');
    END IF;
    IF p_decision='catch' THEN
      UPDATE gm_combat.deflect_missile_windows_2014
         SET status='caught',caught=true,last_decision='catch',
             result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',true),
             updated_at=clock_timestamp()
       WHERE window_id=p_window_id;
      RETURN jsonb_build_object('status','caught','window_id',p_window_id,
        'missile_name',v_window.missile_name);
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status='resolved',last_decision='drop',
           result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',false),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status','resolved','window_id',p_window_id,'caught',false);
  END IF;

  -- The caught missile may be thrown as part of the same reaction. Range,
  -- target AC, cover, DEX/proficiency, attack roll, Ki and damage are server-owned.
  IF v_window.status<>'caught' OR NOT v_window.caught
     OR nullif(btrim(coalesce(p_throw_target_actor_id,'')),'') IS NULL
     OR p_throw_target_actor_id=v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_NOT_AVAILABLE');
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=p_throw_target_actor_id FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TARGET_INVALID');
  END IF;
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_window.encounter_id::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_GRID_REQUIRED');
  END IF;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_from_count,v_from_x,v_from_y,v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_to_count,v_to_x,v_to_y,v_to_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_throw_target_actor_id;
  IF coalesce(v_from_count,0)<>1 OR coalesce(v_to_count,0)<>1
     OR v_from_x IS NULL OR v_from_y IS NULL OR v_to_x IS NULL OR v_to_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_NOT_MAPPED');
  END IF;
  IF (v_monk.actor_type='player' AND lower(coalesce(v_from_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='player' AND lower(coalesce(v_to_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='npc' AND lower(coalesce(v_to_token->>'kind',''))='pc') THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_KIND_INVALID');
  END IF;
  v_from_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_monk.sheet_snapshot);
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_ACTOR_SIZE_UNKNOWN');
  END IF;
  v_gap_x:=greatest(0,v_from_x-(v_to_x+v_to_size-1),v_to_x-(v_from_x+v_from_size-1));
  v_gap_y:=greatest(0,v_from_y-(v_to_y+v_to_size-1),v_to_y-(v_from_y+v_from_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_OUT_OF_RANGE',
      'distance_ft',v_distance_ft,'normal_range_ft',20,'long_range_ft',60);
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room.id,v_window.encounter_id,v_member::text,p_throw_target_actor_id
  );
  IF v_cover->>'cover_level'='total' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOTAL_COVER');
  END IF;
  v_disadvantage:=v_distance_ft>20 OR gm_scene.dodge_attack_disadvantage_2014(
    v_room.id,v_window.encounter_id,p_throw_target_actor_id,v_member::text
  ) OR gm_scene.ranged_attack_close_hostile_disadvantage_2014(
    v_room.id,v_window.encounter_id,v_member::text
  );
  v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
    nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
  v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
  v_prof:=2+floor((v_level-1)::numeric/4)::integer;
  v_attack_bonus:=v_dex_mod+v_prof;
  v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_disadvantage THEN 1+floor(random()*20)::integer ELSE NULL END;
  v_natural:=CASE WHEN v_natural_b IS NULL THEN v_natural_a ELSE least(v_natural_a,v_natural_b) END;
  v_attack_total:=v_natural+v_dex_mod+v_prof;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice_sides:=CASE WHEN v_level>=17 THEN 10 WHEN v_level>=11 THEN 8
    WHEN v_level>=5 THEN 6 ELSE 4 END;
  v_dice_count:=CASE WHEN v_critical THEN 2 ELSE 1 END;
  IF v_hit THEN
    FOR v_i IN 1..v_dice_count LOOP
      v_reduction_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_reduction_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_reduction_roll);
    END LOOP;
    v_damage:=greatest(0,v_damage_sum+v_dex_mod);
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_NO_KI');
  END IF;
  v_ki_remaining:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_CHARACTER_MISSING'; END IF;
  v_new_ki_state:=jsonb_build_object('max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_SYNC_FAILED'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
      coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_APPROVED_SHEET_SYNC_FAILED'; END IF;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
      coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
      jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
        'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','damage','target_actor_id',p_throw_target_actor_id,
    'source_actor_id',v_member::text,'amount',v_damage,
    'damage_type',v_window.damage_type,'magical',v_window.magical
  ));
  v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
  v_key:='deflect-missiles:'||p_window_id::text||':throw';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||p_throw_target_actor_id,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
  PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBAT_APPLY_FAILED: %',v_result->>'error_code';
  END IF;
  v_result:=jsonb_build_object(
    'missile_name',v_window.missile_name,'target_actor_id',p_throw_target_actor_id,
    'attack_d20',CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END,
    'attack_total',v_attack_total,'attack_bonus',v_dex_mod+v_prof,
    'target_ac',v_target_ac,'distance_ft',v_distance_ft,
    'normal_range_ft',20,'long_range_ft',60,
    'disadvantage',v_disadvantage,'critical',v_critical,'hit',v_hit,
    'damage_dice_sides',v_dice_sides,'damage_dice',v_damage_dice,
    'damage',v_damage,'damage_type',v_window.damage_type,
    'ki_spent',1,'ki_remaining',v_ki_remaining,
    'combat_result',v_result
  );
  UPDATE gm_combat.deflect_missile_windows_2014
     SET status='thrown',last_decision='throw',result=coalesce(result,'{}'::jsonb)||jsonb_build_object('throw_result',v_result),
         updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status','thrown','window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) TO authenticated;

DO $patch_deflect_idempotency$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)'::regprocedure
  );
  v_old:=E'  IF p_decision IN (''deflect'',''pass'') THEN';
  v_new:=E'  IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL AND (\n'
    ||E'       (p_decision=''deflect'' AND v_window.status IN (''deflected'',''resolved''))\n'
    ||E'       OR (p_decision=''pass'' AND v_window.status=''passed'')\n'
    ||E'       OR (p_decision=''catch'' AND v_window.status=''caught'')\n'
    ||E'       OR (p_decision=''drop'' AND v_window.status=''resolved'')\n'
    ||E'       OR (p_decision=''throw'' AND v_window.status=''thrown'')) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''duplicate'',''window_id'',p_window_id,\n'
    ||E'      ''stage'',v_window.status,''result'',v_window.result);\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_IDEMPOTENCY_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_deflect_idempotency$;

NOTIFY pgrst,'reload schema';
COMMIT;

  ),
  catchable boolean NOT NULL DEFAULT false,
  free_hand_available boolean NOT NULL DEFAULT false,
  expected_revision bigint NOT NULL CHECK (expected_revision >= 1),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','deflected','caught','passed','resolved','thrown')),
  reduction_roll integer CHECK (reduction_roll BETWEEN 0 AND 10),
  reduction_total integer CHECK (reduction_total >= 0),
  damage_after_reduction integer CHECK (damage_after_reduction BETWEEN 0 AND 99999),
  caught boolean NOT NULL DEFAULT false,
  last_decision text,
  result jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT deflect_missile_encounter_fk
    FOREIGN KEY (encounter_id)
    REFERENCES gm_combat.encounters(encounter_id) ON DELETE CASCADE
);

CREATE UNIQUE INDEX deflect_missile_receipt_unique_2014
  ON gm_combat.deflect_missile_windows_2014(attack_receipt_id)
  WHERE attack_receipt_id IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_effect_key_unique_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,source_idempotency_key)
  WHERE source_idempotency_key IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_one_open_window_2014
  ON gm_combat.deflect_missile_windows_2014(encounter_id)
  WHERE status IN ('pending','deflected','caught');
CREATE INDEX deflect_missile_target_pending_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,target_actor_id,status,created_at DESC);

ALTER TABLE gm_combat.deflect_missile_windows_2014 OWNER TO postgres;
ALTER TABLE gm_combat.deflect_missile_windows_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.deflect_missile_windows_2014 FROM PUBLIC,anon,authenticated,service_role;
COMMENT ON TABLE gm_combat.deflect_missile_windows_2014 IS
  'Server-owned D&D 5e 2014 Deflect Missiles reaction window. Damage is held until the target Monk resolves the reaction.';

-- Extend the generic V5 damage-owner path for explicitly identified GM/NPC ranged-weapon hits.
-- Existing untagged damage remains unchanged; generic damage is never guessed to be an attack.
DO $patch_combat_effects$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
  );

  v_old:='  v_now timestamptz := clock_timestamp();';
  v_new:=v_old||E'\n  v_deflect_effect jsonb;\n  v_deflect_target gm_combat.combatant_states%ROWTYPE;\n  v_deflect_reaction gm_combat.combatant_reaction_states%ROWTYPE;\n  v_deflect_window gm_combat.deflect_missile_windows_2014%ROWTYPE;\n  v_deflect_level integer;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_window_id uuid;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT EXISTS (SELECT 1 FROM gm_combat.combatant_states WHERE encounter_id=p_encounter_id) THEN\n    RAISE EXCEPTION ''V5_COMBATANT_STATE_NOT_SEEDED'';\n  END IF;';
  v_new:=E'  SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n   WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n     AND status IN (''pending'',''deflected'',''caught'') FOR UPDATE;\n  IF FOUND AND current_setting(''gm_combat.deflect_window_id'',true) IS DISTINCT FROM v_deflect_window.window_id::text\n     AND v_deflect_window.source_idempotency_key IS DISTINCT FROM p_idempotency_key THEN\n    RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n      ''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'',''window_id'',v_deflect_window.window_id);\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PENDING_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- GM ranged-reaction source-key replay must happen before the encounter
  -- revision guard because resolving the defender's reaction advances it.
  v_old:=E'  SELECT * INTO v_encounter FROM gm_combat.encounters\n   WHERE encounter_id=p_encounter_id AND room_id=p_room_id\n   FOR UPDATE;';
  v_new:=E'  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n'
    ||E'    SELECT value INTO v_deflect_effect FROM jsonb_array_elements(p_effects)\n'
    ||E'     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon'' LIMIT 1;\n'
    ||E'    IF v_deflect_effect IS NOT NULL THEN\n'
    ||E'      SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n'
    ||E'       WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n'
    ||E'      IF FOUND THEN\n'
    ||E'        IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n'
    ||E'           OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n'
    ||E'            ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n'
    ||E'        END IF;\n'
    ||E'        IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n'
    ||E'            ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'            ''target_actor_id'',v_deflect_window.target_actor_id,\n'
    ||E'            ''damage_held'',v_deflect_window.incoming_damage,''stage'',v_deflect_window.status);\n'
    ||E'        END IF;\n'
    ||E'        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n'
    ||E'          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'          ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n'
    ||E'      END IF;\n'
    ||E'    END IF;\n'
    ||E'  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_GM_REPLAY_EARLY_LOOKUP_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  FOR v_effect IN SELECT value FROM jsonb_array_elements(p_effects)\n  LOOP';
  v_new:=E'  -- A GM/NPC ranged-weapon hit must be tagged explicitly by the attack resolver.\n  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n    SELECT value INTO v_deflect_effect\n      FROM jsonb_array_elements(p_effects)\n     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon''\n     LIMIT 1;\n  END IF;\n  IF v_deflect_effect IS NOT NULL THEN\n    SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n     WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n    IF FOUND THEN\n      IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n         OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n          ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n      END IF;\n      IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n          ''target_actor_id'',v_deflect_window.target_actor_id,\n          ''damage_held'',v_deflect_window.incoming_damage,\n          ''stage'',v_deflect_window.status);\n      END IF;\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n        ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n        ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n    END IF;\n    IF jsonb_array_length(p_effects)<>1\n       OR coalesce(v_deflect_effect #>> ''{missile_context,missile_name}'','''')='''' THEN\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n        ''error_code'',''DEFLECT_MISSILES_ATTACK_CONTEXT_INVALID'');\n    END IF;\n    SELECT * INTO v_deflect_target FROM gm_combat.combatant_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_deflect_effect->>''target_actor_id'' FOR UPDATE;\n    IF FOUND AND v_deflect_target.actor_type=''player''\n       AND translate(lower(coalesce(v_deflect_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n       AND coalesce(v_deflect_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n       AND (v_deflect_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n       AND v_deflect_target.hit_points>0\n       AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_deflect_target.conditions,''[]''::jsonb)) c(value)\n         WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n           IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n      SELECT * INTO v_deflect_reaction FROM gm_combat.combatant_reaction_states\n       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n         AND actor_id=v_deflect_target.actor_id FOR UPDATE;\n      IF FOUND AND v_deflect_reaction.reaction_available THEN\n        v_deflect_catchable:=coalesce((v_deflect_effect #>> ''{missile_context,missile_catchable}'')::boolean,false);\n        IF jsonb_typeof(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n          SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n            INTO v_deflect_hands_used,v_deflect_two_handed\n            FROM jsonb_array_elements(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n        END IF;\n        v_deflect_window_id:=gen_random_uuid();\n        INSERT INTO gm_combat.deflect_missile_windows_2014(\n          window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n          source_idempotency_key,source_effect,incoming_damage,damage_type,magical,\n          weapon_name,missile_name,catchable,free_hand_available,expected_revision\n        ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_deflect_target.actor_id,\n          coalesce(v_deflect_effect->>''source_actor_id'',''gm:''||p_gm_user_id::text),''gm_effect'',\n          p_idempotency_key,v_deflect_effect,(v_deflect_effect->>''amount'')::integer,\n          lower(v_deflect_effect->>''damage_type''),coalesce((v_deflect_effect #>> ''{missile_context,magical}'')::boolean,false),\n          nullif(v_deflect_effect #>> ''{missile_context,weapon_name}'',''''),v_deflect_effect #>> ''{missile_context,missile_name}'',\n          v_deflect_catchable,(v_deflect_hands_used<2 AND NOT v_deflect_two_handed),p_expected_revision);\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window_id,\n          ''target_actor_id'',v_deflect_target.actor_id,\n          ''damage_held'',(v_deflect_effect->>''amount'')::integer,\n          ''missile_name'',v_deflect_effect #>> ''{missile_context,missile_name}'',\n          ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n            ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n      END IF;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PREFLIGHT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_combat_effects$;

-- Extend and patch the player S-02 weapon receipt owner without replacing newer
-- Extra Attack, Flurry, Sneak Attack, ammunition, and resource synchronization logic.
DO $patch_s02_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );

  v_old:='  v_new_ki_state jsonb;';
  v_new:=v_old||E'\n  v_deflect_triggered boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_free_hand boolean:=false;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_reaction_available boolean:=false;\n  v_deflect_monk_level integer:=0;\n  v_deflect_window_id uuid;\n  v_deflect_revision bigint;\n  v_deflect_pending jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT FOUND OR v_encounter.status<>''active''\n     OR v_encounter.created_by IS NULL THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_S02_ATTACK_ENCOUNTER_NOT_ACTIVE'');\n  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (SELECT 1 FROM gm_combat.deflect_missile_windows_2014 w\n      WHERE w.room_id=p_room_id AND w.encounter_id=p_encounter_id\n        AND w.status IN (''pending'',''deflected'',''caught'')\n        AND w.attack_receipt_id IS DISTINCT FROM p_receipt_id) THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'');\n  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF coalesce((v_attack->>''sneak_attack_applied'')::boolean,false) THEN';
  v_new:=E'  -- S-02 receipts contain only weapon attacks. A positive normal range therefore\n  -- identifies a ranged weapon attack (including a thrown weapon), not a spell attack.\n  IF v_hit AND NOT v_monk_flurry\n     AND coalesce(v_attack->>''range_normal_ft'','''') ~ ''^[1-9][0-9]*$''\n     AND v_target.actor_type=''player''\n     AND translate(lower(coalesce(v_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n     AND coalesce(v_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n     AND (v_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n     AND v_target.hit_points>0\n     AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n       WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n         IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n    SELECT reaction_available INTO v_deflect_reaction_available\n      FROM gm_combat.combatant_reaction_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_target.actor_id FOR UPDATE;\n    IF coalesce(v_deflect_reaction_available,false) THEN\n      v_deflect_monk_level:=(v_target.sheet_snapshot->>''level'')::integer;\n      v_deflect_catchable:=\n        (coalesce((v_attack->>''ammunition_required'')::boolean,false)\n          AND nullif(v_attack->>''ammunition_name'','''') IS NOT NULL)\n        OR coalesce((v_attack->>''thrown_attack'')::boolean,false)\n        OR lower(coalesce(v_attack->>''weapon_name'','''')) IN\n          (''dagger'',''hançer'',''handaxe'',''el baltası'',''light hammer'',''hafif çekiç'',\n           ''dart'',''ok'',''arrow'',''javelin'',''mızrak'',''spear'',''trident'',''üç dişli mızrak'',''net'',''ağ'');\n      IF jsonb_typeof(v_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n        SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n          INTO v_deflect_hands_used,v_deflect_two_handed\n          FROM jsonb_array_elements(v_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n      END IF;\n      v_deflect_free_hand:=(v_deflect_hands_used<2 AND NOT v_deflect_two_handed);\n      v_deflect_triggered:=true;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_TRIGGER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,';
  v_new:='    ''amount'',CASE WHEN v_hit AND NOT v_deflect_triggered THEN v_damage ELSE 0 END,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_HOLD_DAMAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  UPDATE gm_s02.receipts\n     SET v5_combat_applied_at=clock_timestamp(),\n         v5_combat_operation_id=p_operation_id,\n         v5_combat_apply_result=v_result\n   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;';
  v_new:=E'  IF v_deflect_triggered THEN\n    SELECT revision INTO v_deflect_revision FROM gm_combat.encounters\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;\n    v_deflect_window_id:=gen_random_uuid();\n    INSERT INTO gm_combat.deflect_missile_windows_2014(\n      window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n      attack_receipt_id,incoming_damage,damage_type,magical,weapon_name,missile_name,\n      catchable,free_hand_available,expected_revision\n    ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_target.actor_id,p_member_id::text,\n      ''s02_attack'',p_receipt_id,v_damage,v_damage_type,v_magical,\n      coalesce(v_attack->>''weapon_name'',''Menzilli silah''),\n      coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      v_deflect_catchable,v_deflect_free_hand,v_deflect_revision);\n    v_deflect_pending:=jsonb_build_object(\n      ''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n      ''receipt_id'',p_receipt_id,''window_id'',v_deflect_window_id,\n      ''attack_outcome'',''hit'',''attack_result'',v_attack,\n      ''damage_held'',v_damage,''target_actor_id'',v_target.actor_id,\n      ''target_name'',v_target.display_name,\n      ''missile_name'',coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n        ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n    UPDATE gm_s02.receipts\n       SET v5_combat_applied_at=clock_timestamp(),\n           v5_combat_operation_id=p_operation_id,\n           v5_combat_apply_result=v_deflect_pending\n     WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;\n    RETURN v_deflect_pending;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_attack$;

CREATE OR REPLACE FUNCTION public.s02_get_pending_deflect_missiles_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_targets jsonb:='[]'::jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status IN ('pending','deflected','caught')
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',actor_id,'name',display_name,'actor_type',actor_type,
      'armor_class',armor_class
    ) ORDER BY display_name),'[]'::jsonb)
    INTO v_targets
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id<>v_member::text AND hit_points>0;
  RETURN jsonb_build_object(
    'status',v_window.status,'window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),
      CASE WHEN v_window.attacker_actor_id LIKE 'gm:%' THEN 'Oyun Yöneticisi'
           ELSE 'Saldıran yaratık' END),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'weapon_name',v_window.weapon_name,'missile_name',v_window.missile_name,
    'catchable',v_window.catchable AND v_window.free_hand_available,
    'free_hand_available',v_window.free_hand_available,
    'reduction_roll',v_window.reduction_roll,'reduction_total',v_window.reduction_total,
    'damage_after_reduction',v_window.damage_after_reduction,
    'caught',v_window.caught,'result',v_window.result,
    'throw_targets',v_targets
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) TO authenticated;


CREATE OR REPLACE FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_attacker_size integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_attacker_token_count integer;
  v_hostile record;
  v_hostile_size integer;
  v_gap_x integer;
  v_gap_y integer;
BEGIN
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;
  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  IF NOT FOUND OR v_attacker.hit_points<=0 OR v_attacker.actor_type<>'player' THEN
    RETURN false;
  END IF;
  SELECT count(*),min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_attacker_token_count,v_attacker_x,v_attacker_y,v_attacker_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_attacker_actor_id;
  IF v_attacker_token_count<>1 OR v_attacker_x IS NULL OR v_attacker_y IS NULL
     OR lower(coalesce(v_attacker_token->>'kind',''))<>'pc' THEN
    RETURN false;
  END IF;
  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_attacker.sheet_snapshot);
  IF v_attacker_size IS NULL THEN RETURN false; END IF;

  FOR v_hostile IN
    SELECT c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot,
           count(*) token_count,
           min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END) token_x,
           min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END) token_y,
           min(lower(coalesce(e.value->>'kind',''))) token_kind
      FROM gm_combat.combatant_states c
      JOIN LATERAL jsonb_array_elements(v_scene.scene_json->'entities') e(value)
        ON e.value->>'actorId'=c.actor_id
     WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
       AND c.actor_id<>p_attacker_actor_id AND c.hit_points>0
       AND lower(coalesce(e.value->>'kind','')) IN ('enemy','ally','pc')
       AND c.actor_type IN ('player','npc')
     GROUP BY c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot
  LOOP
    IF v_hostile.token_count<>1 OR v_hostile.token_x IS NULL OR v_hostile.token_y IS NULL
       OR (v_hostile.actor_type='player' AND v_hostile.token_kind<>'pc')
       OR (v_hostile.actor_type='npc' AND v_hostile.token_kind='pc')
       OR v_hostile.token_kind<>'enemy' THEN
      CONTINUE;
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_hostile.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) THEN
      CONTINUE;
    END IF;
    v_hostile_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_hostile.actor_type,v_hostile.sheet_snapshot
    );
    IF v_hostile_size IS NULL THEN CONTINUE; END IF;
    v_gap_x:=greatest(0,v_attacker_x-(v_hostile.token_x+v_hostile_size-1),
      v_hostile.token_x-(v_attacker_x+v_attacker_size-1));
    v_gap_y:=greatest(0,v_attacker_y-(v_hostile.token_y+v_hostile_size-1),
      v_hostile.token_y-(v_attacker_y+v_attacker_size-1));
    IF greatest(v_gap_x,v_gap_y)*5<=5
       AND gm_scene.combatant_can_see_actor_2014(
         p_room_id,p_encounter_id,v_hostile.actor_id,p_attacker_actor_id
       ) THEN
      RETURN true;
    END IF;
  END LOOP;
  RETURN false;
END;
$fn$;
ALTER FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_resolve_deflect_missiles_2014(
  p_code text,
  p_invite text,
  p_window_id uuid,
  p_decision text,
  p_throw_target_actor_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_monk gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_character jsonb;
  v_new_ki_state jsonb;
  v_ki_remaining integer;
  v_level integer;
  v_dex integer;
  v_dex_mod integer;
  v_prof integer;
  v_reduction_roll integer;
  v_reduction integer;
  v_damage_after integer;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_status text;
  v_old_role text;
  v_old_deflect_window_id text;
  v_command_id uuid;
  v_operation_id uuid;
  v_request_id uuid;
  v_key text;
  v_digest text;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_count integer;
  v_to_count integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_from_size integer;
  v_to_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_cover jsonb;
  v_target_ac integer;
  v_disadvantage boolean:=false;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_dice_sides integer;
  v_dice_count integer;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_sum integer:=0;
  v_attack_bonus integer;
  v_attack_total integer;
  v_hit boolean:=false;
  v_critical boolean:=false;
  v_i integer;
  v_damage integer:=0;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('deflect','pass','catch','drop','throw') THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','DEFLECT_MISSILES_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_monk FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_monk.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_MONK_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_monk.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[3-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_PLAYER_BINDING_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 3 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_LEVEL_INVALID');
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_monk.conditions,'[]'::jsonb)) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
      IN ('incapacitated','unconscious','paralyzed','petrified','stunned')) THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_INCAPACITATED');
  END IF;

  IF p_decision IN ('deflect','pass') THEN
    IF v_window.status<>'pending' THEN
      IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
        RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
      END IF;
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_WINDOW_ALREADY_RESOLVED');
    END IF;
    IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_REVISION_CHANGED');
    END IF;
    IF p_decision='deflect' THEN
      SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text FOR UPDATE;
      IF NOT FOUND OR NOT v_reaction.reaction_available THEN
        RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_REACTION_UNAVAILABLE');
      END IF;
      v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
        nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
      v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
      v_reduction_roll:=1+floor(random()*10)::integer;
      v_reduction:=greatest(0,v_reduction_roll+v_dex_mod+v_level);
      v_damage_after:=greatest(0,v_window.incoming_damage-v_reduction);
    ELSE
      v_reduction_roll:=0;v_reduction:=0;v_damage_after:=v_window.incoming_damage;
    END IF;

    IF v_window.source_kind='s02_attack' THEN
      v_effect:=jsonb_build_object(
        'type','damage','target_actor_id',v_window.target_actor_id,
        'source_actor_id',v_window.attacker_actor_id,
        'amount',v_damage_after,'damage_type',v_window.damage_type,
        'magical',v_window.magical
      );
    ELSE
      v_effect:=(coalesce(v_window.source_effect,'{}'::jsonb) - 'missile_context')
        ||jsonb_build_object(
          'amount',v_damage_after,
          'magical',coalesce((v_window.source_effect #>> '{missile_context,magical}')::boolean,false)
        );
    END IF;
    v_effects:=jsonb_build_array(v_effect);
    v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
    v_key:='deflect-missiles:'||p_window_id::text||':damage';
    v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
    v_old_role:=current_setting('request.jwt.claim.role',true);
    PERFORM set_config('request.jwt.claim.role','service_role',true);
    v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
    PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
    v_result:=public.gm_v5_apply_combat_effects_v1(
      v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
      v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
      v_key,v_digest,v_effects
    );
    PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
    PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
    IF v_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_result;
    END IF;
    IF p_decision='deflect' THEN
      UPDATE gm_combat.combatant_reaction_states
         SET reaction_available=false,last_spent_at=clock_timestamp(),
             revision=revision+1,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text AND reaction_available=true;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_REACTION_ATOMIC_SPEND_FAILED'; END IF;
    END IF;

    v_status:=CASE WHEN p_decision='pass' THEN 'passed'
      WHEN v_damage_after=0 AND v_window.catchable AND v_window.free_hand_available THEN 'deflected'
      ELSE 'resolved' END;
    v_result:=jsonb_build_object(
      'decision',p_decision,'reduction_roll',v_reduction_roll,
      'reduction_total',v_reduction,'incoming_damage',v_window.incoming_damage,
      'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
      'reaction_spent',p_decision='deflect',
      'catch_available',v_status='deflected',
      'missile_name',v_window.missile_name,
      'combat_result',v_result,
      'resulting_revision',v_result->'resulting_revision'
    );
    IF v_window.source_kind='s02_attack' THEN
      UPDATE gm_s02.receipts
         SET v5_combat_apply_result=jsonb_build_object(
           'contract_version','GM_OWNER_RESULT_V1','status','committed',
           'receipt_id',v_window.attack_receipt_id,
           'original_operation_id',v5_combat_operation_id,
           'attack_outcome','hit','attack_result',result,
           'combat_result',v_result->'combat_result',
           'deflect_missiles',v_result,
           'resulting_revision',v_result->'resulting_revision',
           'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
             'action','query_operation','retry_after_ms',0)
         )
       WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
         AND v5_combat_operation_id IS NOT NULL;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status=v_status,last_decision=p_decision,
           reduction_roll=v_reduction_roll,reduction_total=v_reduction,
           damage_after_reduction=v_damage_after,result=v_result,
           expected_revision=coalesce((v_result->>'resulting_revision')::bigint,v_encounter.revision),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
  END IF;

  IF p_decision IN ('catch','drop') THEN
    IF v_window.status<>'deflected' OR v_window.damage_after_reduction<>0
       OR NOT v_window.catchable OR NOT v_window.free_hand_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_CATCH_NOT_AVAILABLE');
    END IF;
    IF p_decision='catch' THEN
      UPDATE gm_combat.deflect_missile_windows_2014
         SET status='caught',caught=true,last_decision='catch',
             result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',true),
             updated_at=clock_timestamp()
       WHERE window_id=p_window_id;
      RETURN jsonb_build_object('status','caught','window_id',p_window_id,
        'missile_name',v_window.missile_name);
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status='resolved',last_decision='drop',
           result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',false),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status','resolved','window_id',p_window_id,'caught',false);
  END IF;

  -- The caught missile may be thrown as part of the same reaction. Range,
  -- target AC, cover, DEX/proficiency, attack roll, Ki and damage are server-owned.
  IF v_window.status<>'caught' OR NOT v_window.caught
     OR nullif(btrim(coalesce(p_throw_target_actor_id,'')),'') IS NULL
     OR p_throw_target_actor_id=v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_NOT_AVAILABLE');
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=p_throw_target_actor_id FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TARGET_INVALID');
  END IF;
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_window.encounter_id::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_GRID_REQUIRED');
  END IF;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_from_count,v_from_x,v_from_y,v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_to_count,v_to_x,v_to_y,v_to_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_throw_target_actor_id;
  IF coalesce(v_from_count,0)<>1 OR coalesce(v_to_count,0)<>1
     OR v_from_x IS NULL OR v_from_y IS NULL OR v_to_x IS NULL OR v_to_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_NOT_MAPPED');
  END IF;
  IF (v_monk.actor_type='player' AND lower(coalesce(v_from_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='player' AND lower(coalesce(v_to_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='npc' AND lower(coalesce(v_to_token->>'kind',''))='pc') THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_KIND_INVALID');
  END IF;
  v_from_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_monk.sheet_snapshot);
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_ACTOR_SIZE_UNKNOWN');
  END IF;
  v_gap_x:=greatest(0,v_from_x-(v_to_x+v_to_size-1),v_to_x-(v_from_x+v_from_size-1));
  v_gap_y:=greatest(0,v_from_y-(v_to_y+v_to_size-1),v_to_y-(v_from_y+v_from_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_OUT_OF_RANGE',
      'distance_ft',v_distance_ft,'normal_range_ft',20,'long_range_ft',60);
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room.id,v_window.encounter_id,v_member::text,p_throw_target_actor_id
  );
  IF v_cover->>'cover_level'='total' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOTAL_COVER');
  END IF;
  v_disadvantage:=v_distance_ft>20 OR gm_scene.dodge_attack_disadvantage_2014(
    v_room.id,v_window.encounter_id,p_throw_target_actor_id,v_member::text
  ) OR gm_scene.ranged_attack_close_hostile_disadvantage_2014(
    v_room.id,v_window.encounter_id,v_member::text
  );
  v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
    nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
  v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
  v_prof:=2+floor((v_level-1)::numeric/4)::integer;
  v_attack_bonus:=v_dex_mod+v_prof;
  v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_disadvantage THEN 1+floor(random()*20)::integer ELSE NULL END;
  v_natural:=CASE WHEN v_natural_b IS NULL THEN v_natural_a ELSE least(v_natural_a,v_natural_b) END;
  v_attack_total:=v_natural+v_dex_mod+v_prof;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice_sides:=CASE WHEN v_level>=17 THEN 10 WHEN v_level>=11 THEN 8
    WHEN v_level>=5 THEN 6 ELSE 4 END;
  v_dice_count:=CASE WHEN v_critical THEN 2 ELSE 1 END;
  IF v_hit THEN
    FOR v_i IN 1..v_dice_count LOOP
      v_reduction_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_reduction_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_reduction_roll);
    END LOOP;
    v_damage:=greatest(0,v_damage_sum+v_dex_mod);
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_NO_KI');
  END IF;
  v_ki_remaining:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_CHARACTER_MISSING'; END IF;
  v_new_ki_state:=jsonb_build_object('max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_SYNC_FAILED'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
      coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_APPROVED_SHEET_SYNC_FAILED'; END IF;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
      coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
      jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
        'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','damage','target_actor_id',p_throw_target_actor_id,
    'source_actor_id',v_member::text,'amount',v_damage,
    'damage_type',v_window.damage_type,'magical',v_window.magical
  ));
  v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
  v_key:='deflect-missiles:'||p_window_id::text||':throw';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||p_throw_target_actor_id,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
  PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBAT_APPLY_FAILED: %',v_result->>'error_code';
  END IF;
  v_result:=jsonb_build_object(
    'missile_name',v_window.missile_name,'target_actor_id',p_throw_target_actor_id,
    'attack_d20',CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END,
    'attack_total',v_attack_total,'attack_bonus',v_dex_mod+v_prof,
    'target_ac',v_target_ac,'distance_ft',v_distance_ft,
    'normal_range_ft',20,'long_range_ft',60,
    'disadvantage',v_disadvantage,'critical',v_critical,'hit',v_hit,
    'damage_dice_sides',v_dice_sides,'damage_dice',v_damage_dice,
    'damage',v_damage,'damage_type',v_window.damage_type,
    'ki_spent',1,'ki_remaining',v_ki_remaining,
    'combat_result',v_result
  );
  UPDATE gm_combat.deflect_missile_windows_2014
     SET status='thrown',last_decision='throw',result=coalesce(result,'{}'::jsonb)||jsonb_build_object('throw_result',v_result),
         updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status','thrown','window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) TO authenticated;

DO $patch_deflect_idempotency$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)'::regprocedure
  );
  v_old:=E'  IF p_decision IN (''deflect'',''pass'') THEN';
  v_new:=E'  IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL AND (\n'
    ||E'       (p_decision=''deflect'' AND v_window.status IN (''deflected'',''resolved''))\n'
    ||E'       OR (p_decision=''pass'' AND v_window.status=''passed'')\n'
    ||E'       OR (p_decision=''catch'' AND v_window.status=''caught'')\n'
    ||E'       OR (p_decision=''drop'' AND v_window.status=''resolved'')\n'
    ||E'       OR (p_decision=''throw'' AND v_window.status=''thrown'')) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''duplicate'',''window_id'',p_window_id,\n'
    ||E'      ''stage'',v_window.status,''result'',v_window.result);\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_IDEMPOTENCY_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_deflect_idempotency$;

NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_CAUGHT_DAMAGE_DIE_INVALID');
  END IF;
  v_dice_count:=split_part(v_window.missile_damage_formula,'d',1)::integer;
  v_dice_sides:=split_part(v_window.missile_damage_formula,'d',2)::integer;
  IF v_critical THEN v_dice_count:=v_dice_count*2; END IF;
  IF v_hit THEN
    FOR v_i IN 1..v_dice_count LOOP
      v_reduction_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_reduction_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_reduction_roll);
    END LOOP;
    v_damage:=greatest(0,v_damage_sum+v_dex_mod);
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_NO_KI');
  END IF;
  v_ki_remaining:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_CHARACTER_MISSING'; END IF;
  v_new_ki_state:=jsonb_build_object('max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_SYNC_FAILED'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
      coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_APPROVED_SHEET_SYNC_FAILED'; END IF;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
      coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
      jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
        'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','damage','target_actor_id',p_throw_target_actor_id,
    'source_actor_id',v_member::text,'amount',v_damage,
    'damage_type',v_window.damage_type,'magical',v_window.magical
  ));
  v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
  v_key:='deflect-missiles:'||p_window_id::text||':throw';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||p_throw_target_actor_id,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
  PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBAT_APPLY_FAILED: %',v_result->>'error_code';
  END IF;
  v_result:=jsonb_build_object(
    'missile_name',v_window.missile_name,'target_actor_id',p_throw_target_actor_id,
    'attack_d20',CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END,
    'attack_total',v_attack_total,'attack_bonus',v_dex_mod+v_prof,
    'target_ac',v_target_ac,'distance_ft',v_distance_ft,
    'normal_range_ft',20,'long_range_ft',60,
    'disadvantage',v_disadvantage,'critical',v_critical,'hit',v_hit,
    'damage_dice_sides',v_dice_sides,'damage_dice',v_damage_dice,
    'damage',v_damage,'damage_type',v_window.damage_type,
    'ki_spent',1,'ki_remaining',v_ki_remaining,
    'combat_result',v_result
  );
  UPDATE gm_combat.deflect_missile_windows_2014
     SET status='thrown',last_decision='throw',result=coalesce(result,'{}'::jsonb)||jsonb_build_object('throw_result',v_result),
         updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status','thrown','window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) TO authenticated;

DO $patch_deflect_idempotency$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)'::regprocedure
  );
  v_old:=E'  IF p_decision IN (''deflect'',''pass'') THEN';
  v_new:=E'  IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL AND (\n'
    ||E'       (p_decision=''deflect'' AND v_window.status IN (''deflected'',''resolved''))\n'
    ||E'       OR (p_decision=''pass'' AND v_window.status=''passed'')\n'
    ||E'       OR (p_decision=''catch'' AND v_window.status=''caught'')\n'
    ||E'       OR (p_decision=''drop'' AND v_window.status=''resolved'')\n'
    ||E'       OR (p_decision=''throw'' AND v_window.status=''thrown'')) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''duplicate'',''window_id'',p_window_id,\n'
    ||E'      ''stage'',v_window.status,''result'',v_window.result);\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_IDEMPOTENCY_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_deflect_idempotency$;

NOTIFY pgrst,'reload schema';
COMMIT;

  ),
  catchable boolean NOT NULL DEFAULT false,
  free_hand_available boolean NOT NULL DEFAULT false,
  expected_revision bigint NOT NULL CHECK (expected_revision >= 1),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','deflected','caught','passed','resolved','thrown')),
  reduction_roll integer CHECK (reduction_roll BETWEEN 0 AND 10),
  reduction_total integer CHECK (reduction_total >= 0),
  damage_after_reduction integer CHECK (damage_after_reduction BETWEEN 0 AND 99999),
  caught boolean NOT NULL DEFAULT false,
  last_decision text,
  result jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT deflect_missile_encounter_fk
    FOREIGN KEY (encounter_id)
    REFERENCES gm_combat.encounters(encounter_id) ON DELETE CASCADE
);

CREATE UNIQUE INDEX deflect_missile_receipt_unique_2014
  ON gm_combat.deflect_missile_windows_2014(attack_receipt_id)
  WHERE attack_receipt_id IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_effect_key_unique_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,source_idempotency_key)
  WHERE source_idempotency_key IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_one_open_window_2014
  ON gm_combat.deflect_missile_windows_2014(encounter_id)
  WHERE status IN ('pending','deflected','caught');
CREATE INDEX deflect_missile_target_pending_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,target_actor_id,status,created_at DESC);

ALTER TABLE gm_combat.deflect_missile_windows_2014 OWNER TO postgres;
ALTER TABLE gm_combat.deflect_missile_windows_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.deflect_missile_windows_2014 FROM PUBLIC,anon,authenticated,service_role;
COMMENT ON TABLE gm_combat.deflect_missile_windows_2014 IS
  'Server-owned D&D 5e 2014 Deflect Missiles reaction window. Damage is held until the target Monk resolves the reaction.';

-- Extend the generic V5 damage-owner path for explicitly identified GM/NPC ranged-weapon hits.
-- Existing untagged damage remains unchanged; generic damage is never guessed to be an attack.
DO $patch_combat_effects$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
  );

  v_old:='  v_now timestamptz := clock_timestamp();';
  v_new:=v_old||E'\n  v_deflect_effect jsonb;\n  v_deflect_target gm_combat.combatant_states%ROWTYPE;\n  v_deflect_reaction gm_combat.combatant_reaction_states%ROWTYPE;\n  v_deflect_window gm_combat.deflect_missile_windows_2014%ROWTYPE;\n  v_deflect_level integer;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_window_id uuid;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT EXISTS (SELECT 1 FROM gm_combat.combatant_states WHERE encounter_id=p_encounter_id) THEN\n    RAISE EXCEPTION ''V5_COMBATANT_STATE_NOT_SEEDED'';\n  END IF;';
  v_new:=E'  SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n   WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n     AND status IN (''pending'',''deflected'',''caught'') FOR UPDATE;\n  IF FOUND AND current_setting(''gm_combat.deflect_window_id'',true) IS DISTINCT FROM v_deflect_window.window_id::text\n     AND v_deflect_window.source_idempotency_key IS DISTINCT FROM p_idempotency_key THEN\n    RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n      ''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'',''window_id'',v_deflect_window.window_id);\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PENDING_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- GM ranged-reaction source-key replay must happen before the encounter
  -- revision guard because resolving the defender's reaction advances it.
  v_old:=E'  SELECT * INTO v_encounter FROM gm_combat.encounters\n   WHERE encounter_id=p_encounter_id AND room_id=p_room_id\n   FOR UPDATE;';
  v_new:=E'  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n'
    ||E'    SELECT value INTO v_deflect_effect FROM jsonb_array_elements(p_effects)\n'
    ||E'     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon'' LIMIT 1;\n'
    ||E'    IF v_deflect_effect IS NOT NULL THEN\n'
    ||E'      SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n'
    ||E'       WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n'
    ||E'      IF FOUND THEN\n'
    ||E'        IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n'
    ||E'           OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n'
    ||E'            ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n'
    ||E'        END IF;\n'
    ||E'        IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n'
    ||E'            ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'            ''target_actor_id'',v_deflect_window.target_actor_id,\n'
    ||E'            ''damage_held'',v_deflect_window.incoming_damage,''stage'',v_deflect_window.status);\n'
    ||E'        END IF;\n'
    ||E'        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n'
    ||E'          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'          ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n'
    ||E'      END IF;\n'
    ||E'    END IF;\n'
    ||E'  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_GM_REPLAY_EARLY_LOOKUP_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  FOR v_effect IN SELECT value FROM jsonb_array_elements(p_effects)\n  LOOP';
  v_new:=E'  -- A GM/NPC ranged-weapon hit must be tagged explicitly by the attack resolver.\n  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n    SELECT value INTO v_deflect_effect\n      FROM jsonb_array_elements(p_effects)\n     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon''\n     LIMIT 1;\n  END IF;\n  IF v_deflect_effect IS NOT NULL THEN\n    SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n     WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n    IF FOUND THEN\n      IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n         OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n          ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n      END IF;\n      IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n          ''target_actor_id'',v_deflect_window.target_actor_id,\n          ''damage_held'',v_deflect_window.incoming_damage,\n          ''stage'',v_deflect_window.status);\n      END IF;\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n        ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n        ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n    END IF;\n    IF jsonb_array_length(p_effects)<>1\n       OR coalesce(v_deflect_effect #>> ''{missile_context,missile_name}'','''')='''' THEN\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n        ''error_code'',''DEFLECT_MISSILES_ATTACK_CONTEXT_INVALID'');\n    END IF;\n    SELECT * INTO v_deflect_target FROM gm_combat.combatant_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_deflect_effect->>''target_actor_id'' FOR UPDATE;\n    IF FOUND AND v_deflect_target.actor_type=''player''\n       AND translate(lower(coalesce(v_deflect_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n       AND coalesce(v_deflect_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n       AND (v_deflect_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n       AND v_deflect_target.hit_points>0\n       AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_deflect_target.conditions,''[]''::jsonb)) c(value)\n         WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n           IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n      SELECT * INTO v_deflect_reaction FROM gm_combat.combatant_reaction_states\n       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n         AND actor_id=v_deflect_target.actor_id FOR UPDATE;\n      IF FOUND AND v_deflect_reaction.reaction_available THEN\n        v_deflect_catchable:=coalesce((v_deflect_effect #>> ''{missile_context,missile_catchable}'')::boolean,false);\n        IF jsonb_typeof(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n          SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n            INTO v_deflect_hands_used,v_deflect_two_handed\n            FROM jsonb_array_elements(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n        END IF;\n        v_deflect_window_id:=gen_random_uuid();\n        INSERT INTO gm_combat.deflect_missile_windows_2014(\n          window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n          source_idempotency_key,source_effect,incoming_damage,damage_type,magical,\n          weapon_name,missile_name,catchable,free_hand_available,expected_revision\n        ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_deflect_target.actor_id,\n          coalesce(v_deflect_effect->>''source_actor_id'',''gm:''||p_gm_user_id::text),''gm_effect'',\n          p_idempotency_key,v_deflect_effect,(v_deflect_effect->>''amount'')::integer,\n          lower(v_deflect_effect->>''damage_type''),coalesce((v_deflect_effect #>> ''{missile_context,magical}'')::boolean,false),\n          nullif(v_deflect_effect #>> ''{missile_context,weapon_name}'',''''),v_deflect_effect #>> ''{missile_context,missile_name}'',\n          v_deflect_catchable,(v_deflect_hands_used<2 AND NOT v_deflect_two_handed),p_expected_revision);\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window_id,\n          ''target_actor_id'',v_deflect_target.actor_id,\n          ''damage_held'',(v_deflect_effect->>''amount'')::integer,\n          ''missile_name'',v_deflect_effect #>> ''{missile_context,missile_name}'',\n          ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n            ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n      END IF;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PREFLIGHT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_combat_effects$;

-- Extend and patch the player S-02 weapon receipt owner without replacing newer
-- Extra Attack, Flurry, Sneak Attack, ammunition, and resource synchronization logic.
DO $patch_s02_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );

  v_old:='  v_new_ki_state jsonb;';
  v_new:=v_old||E'\n  v_deflect_triggered boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_free_hand boolean:=false;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_reaction_available boolean:=false;\n  v_deflect_monk_level integer:=0;\n  v_deflect_window_id uuid;\n  v_deflect_revision bigint;\n  v_deflect_pending jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT FOUND OR v_encounter.status<>''active''\n     OR v_encounter.created_by IS NULL THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_S02_ATTACK_ENCOUNTER_NOT_ACTIVE'');\n  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (SELECT 1 FROM gm_combat.deflect_missile_windows_2014 w\n      WHERE w.room_id=p_room_id AND w.encounter_id=p_encounter_id\n        AND w.status IN (''pending'',''deflected'',''caught'')\n        AND w.attack_receipt_id IS DISTINCT FROM p_receipt_id) THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'');\n  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF coalesce((v_attack->>''sneak_attack_applied'')::boolean,false) THEN';
  v_new:=E'  -- S-02 receipts contain only weapon attacks. A positive normal range therefore\n  -- identifies a ranged weapon attack (including a thrown weapon), not a spell attack.\n  IF v_hit AND NOT v_monk_flurry\n     AND coalesce(v_attack->>''range_normal_ft'','''') ~ ''^[1-9][0-9]*$''\n     AND v_target.actor_type=''player''\n     AND translate(lower(coalesce(v_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n     AND coalesce(v_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n     AND (v_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n     AND v_target.hit_points>0\n     AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n       WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n         IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n    SELECT reaction_available INTO v_deflect_reaction_available\n      FROM gm_combat.combatant_reaction_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_target.actor_id FOR UPDATE;\n    IF coalesce(v_deflect_reaction_available,false) THEN\n      v_deflect_monk_level:=(v_target.sheet_snapshot->>''level'')::integer;\n      v_deflect_catchable:=\n        (coalesce((v_attack->>''ammunition_required'')::boolean,false)\n          AND nullif(v_attack->>''ammunition_name'','''') IS NOT NULL)\n        OR coalesce((v_attack->>''thrown_attack'')::boolean,false)\n        OR lower(coalesce(v_attack->>''weapon_name'','''')) IN\n          (''dagger'',''hançer'',''handaxe'',''el baltası'',''light hammer'',''hafif çekiç'',\n           ''dart'',''ok'',''arrow'',''javelin'',''mızrak'',''spear'',''trident'',''üç dişli mızrak'',''net'',''ağ'');\n      IF jsonb_typeof(v_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n        SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n          INTO v_deflect_hands_used,v_deflect_two_handed\n          FROM jsonb_array_elements(v_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n      END IF;\n      v_deflect_free_hand:=(v_deflect_hands_used<2 AND NOT v_deflect_two_handed);\n      v_deflect_triggered:=true;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_TRIGGER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,';
  v_new:='    ''amount'',CASE WHEN v_hit AND NOT v_deflect_triggered THEN v_damage ELSE 0 END,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_HOLD_DAMAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  UPDATE gm_s02.receipts\n     SET v5_combat_applied_at=clock_timestamp(),\n         v5_combat_operation_id=p_operation_id,\n         v5_combat_apply_result=v_result\n   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;';
  v_new:=E'  IF v_deflect_triggered THEN\n    SELECT revision INTO v_deflect_revision FROM gm_combat.encounters\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;\n    v_deflect_window_id:=gen_random_uuid();\n    INSERT INTO gm_combat.deflect_missile_windows_2014(\n      window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n      attack_receipt_id,incoming_damage,damage_type,magical,weapon_name,missile_name,\n      catchable,free_hand_available,expected_revision\n    ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_target.actor_id,p_member_id::text,\n      ''s02_attack'',p_receipt_id,v_damage,v_damage_type,v_magical,\n      coalesce(v_attack->>''weapon_name'',''Menzilli silah''),\n      coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      v_deflect_catchable,v_deflect_free_hand,v_deflect_revision);\n    v_deflect_pending:=jsonb_build_object(\n      ''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n      ''receipt_id'',p_receipt_id,''window_id'',v_deflect_window_id,\n      ''attack_outcome'',''hit'',''attack_result'',v_attack,\n      ''damage_held'',v_damage,''target_actor_id'',v_target.actor_id,\n      ''target_name'',v_target.display_name,\n      ''missile_name'',coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n        ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n    UPDATE gm_s02.receipts\n       SET v5_combat_applied_at=clock_timestamp(),\n           v5_combat_operation_id=p_operation_id,\n           v5_combat_apply_result=v_deflect_pending\n     WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;\n    RETURN v_deflect_pending;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_attack$;

CREATE OR REPLACE FUNCTION public.s02_get_pending_deflect_missiles_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_targets jsonb:='[]'::jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status IN ('pending','deflected','caught')
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',actor_id,'name',display_name,'actor_type',actor_type,
      'armor_class',armor_class
    ) ORDER BY display_name),'[]'::jsonb)
    INTO v_targets
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id<>v_member::text AND hit_points>0;
  RETURN jsonb_build_object(
    'status',v_window.status,'window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),
      CASE WHEN v_window.attacker_actor_id LIKE 'gm:%' THEN 'Oyun Yöneticisi'
           ELSE 'Saldıran yaratık' END),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'weapon_name',v_window.weapon_name,'missile_name',v_window.missile_name,
    'catchable',v_window.catchable AND v_window.free_hand_available,
    'free_hand_available',v_window.free_hand_available,
    'reduction_roll',v_window.reduction_roll,'reduction_total',v_window.reduction_total,
    'damage_after_reduction',v_window.damage_after_reduction,
    'caught',v_window.caught,'result',v_window.result,
    'throw_targets',v_targets
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) TO authenticated;


CREATE OR REPLACE FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_attacker_size integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_attacker_token_count integer;
  v_hostile record;
  v_hostile_size integer;
  v_gap_x integer;
  v_gap_y integer;
BEGIN
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;
  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  IF NOT FOUND OR v_attacker.hit_points<=0 OR v_attacker.actor_type<>'player' THEN
    RETURN false;
  END IF;
  SELECT count(*),min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_attacker_token_count,v_attacker_x,v_attacker_y,v_attacker_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_attacker_actor_id;
  IF v_attacker_token_count<>1 OR v_attacker_x IS NULL OR v_attacker_y IS NULL
     OR lower(coalesce(v_attacker_token->>'kind',''))<>'pc' THEN
    RETURN false;
  END IF;
  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_attacker.sheet_snapshot);
  IF v_attacker_size IS NULL THEN RETURN false; END IF;

  FOR v_hostile IN
    SELECT c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot,
           count(*) token_count,
           min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END) token_x,
           min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END) token_y,
           min(lower(coalesce(e.value->>'kind',''))) token_kind
      FROM gm_combat.combatant_states c
      JOIN LATERAL jsonb_array_elements(v_scene.scene_json->'entities') e(value)
        ON e.value->>'actorId'=c.actor_id
     WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
       AND c.actor_id<>p_attacker_actor_id AND c.hit_points>0
       AND lower(coalesce(e.value->>'kind','')) IN ('enemy','ally','pc')
       AND c.actor_type IN ('player','npc')
     GROUP BY c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot
  LOOP
    IF v_hostile.token_count<>1 OR v_hostile.token_x IS NULL OR v_hostile.token_y IS NULL
       OR (v_hostile.actor_type='player' AND v_hostile.token_kind<>'pc')
       OR (v_hostile.actor_type='npc' AND v_hostile.token_kind='pc')
       OR v_hostile.token_kind<>'enemy' THEN
      CONTINUE;
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_hostile.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) THEN
      CONTINUE;
    END IF;
    v_hostile_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_hostile.actor_type,v_hostile.sheet_snapshot
    );
    IF v_hostile_size IS NULL THEN CONTINUE; END IF;
    v_gap_x:=greatest(0,v_attacker_x-(v_hostile.token_x+v_hostile_size-1),
      v_hostile.token_x-(v_attacker_x+v_attacker_size-1));
    v_gap_y:=greatest(0,v_attacker_y-(v_hostile.token_y+v_hostile_size-1),
      v_hostile.token_y-(v_attacker_y+v_attacker_size-1));
    IF greatest(v_gap_x,v_gap_y)*5<=5
       AND gm_scene.combatant_can_see_actor_2014(
         p_room_id,p_encounter_id,v_hostile.actor_id,p_attacker_actor_id
       ) THEN
      RETURN true;
    END IF;
  END LOOP;
  RETURN false;
END;
$fn$;
ALTER FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_resolve_deflect_missiles_2014(
  p_code text,
  p_invite text,
  p_window_id uuid,
  p_decision text,
  p_throw_target_actor_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_monk gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_character jsonb;
  v_new_ki_state jsonb;
  v_ki_remaining integer;
  v_level integer;
  v_dex integer;
  v_dex_mod integer;
  v_prof integer;
  v_reduction_roll integer;
  v_reduction integer;
  v_damage_after integer;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_status text;
  v_old_role text;
  v_old_deflect_window_id text;
  v_command_id uuid;
  v_operation_id uuid;
  v_request_id uuid;
  v_key text;
  v_digest text;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_count integer;
  v_to_count integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_from_size integer;
  v_to_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_cover jsonb;
  v_target_ac integer;
  v_disadvantage boolean:=false;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_dice_sides integer;
  v_dice_count integer;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_sum integer:=0;
  v_attack_bonus integer;
  v_attack_total integer;
  v_hit boolean:=false;
  v_critical boolean:=false;
  v_i integer;
  v_damage integer:=0;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('deflect','pass','catch','drop','throw') THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','DEFLECT_MISSILES_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_monk FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_monk.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_MONK_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_monk.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[3-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_PLAYER_BINDING_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 3 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_LEVEL_INVALID');
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_monk.conditions,'[]'::jsonb)) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
      IN ('incapacitated','unconscious','paralyzed','petrified','stunned')) THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_INCAPACITATED');
  END IF;

  IF p_decision IN ('deflect','pass') THEN
    IF v_window.status<>'pending' THEN
      IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
        RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
      END IF;
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_WINDOW_ALREADY_RESOLVED');
    END IF;
    IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_REVISION_CHANGED');
    END IF;
    IF p_decision='deflect' THEN
      SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text FOR UPDATE;
      IF NOT FOUND OR NOT v_reaction.reaction_available THEN
        RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_REACTION_UNAVAILABLE');
      END IF;
      v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
        nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
      v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
      v_reduction_roll:=1+floor(random()*10)::integer;
      v_reduction:=greatest(0,v_reduction_roll+v_dex_mod+v_level);
      v_damage_after:=greatest(0,v_window.incoming_damage-v_reduction);
    ELSE
      v_reduction_roll:=0;v_reduction:=0;v_damage_after:=v_window.incoming_damage;
    END IF;

    IF v_window.source_kind='s02_attack' THEN
      v_effect:=jsonb_build_object(
        'type','damage','target_actor_id',v_window.target_actor_id,
        'source_actor_id',v_window.attacker_actor_id,
        'amount',v_damage_after,'damage_type',v_window.damage_type,
        'magical',v_window.magical
      );
    ELSE
      v_effect:=(coalesce(v_window.source_effect,'{}'::jsonb) - 'missile_context')
        ||jsonb_build_object(
          'amount',v_damage_after,
          'magical',coalesce((v_window.source_effect #>> '{missile_context,magical}')::boolean,false)
        );
    END IF;
    v_effects:=jsonb_build_array(v_effect);
    v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
    v_key:='deflect-missiles:'||p_window_id::text||':damage';
    v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
    v_old_role:=current_setting('request.jwt.claim.role',true);
    PERFORM set_config('request.jwt.claim.role','service_role',true);
    v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
    PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
    v_result:=public.gm_v5_apply_combat_effects_v1(
      v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
      v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
      v_key,v_digest,v_effects
    );
    PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
    PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
    IF v_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_result;
    END IF;
    IF p_decision='deflect' THEN
      UPDATE gm_combat.combatant_reaction_states
         SET reaction_available=false,last_spent_at=clock_timestamp(),
             revision=revision+1,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text AND reaction_available=true;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_REACTION_ATOMIC_SPEND_FAILED'; END IF;
    END IF;

    v_status:=CASE WHEN p_decision='pass' THEN 'passed'
      WHEN v_damage_after=0 AND v_window.catchable AND v_window.free_hand_available THEN 'deflected'
      ELSE 'resolved' END;
    v_result:=jsonb_build_object(
      'decision',p_decision,'reduction_roll',v_reduction_roll,
      'reduction_total',v_reduction,'incoming_damage',v_window.incoming_damage,
      'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
      'reaction_spent',p_decision='deflect',
      'catch_available',v_status='deflected',
      'missile_name',v_window.missile_name,
      'combat_result',v_result,
      'resulting_revision',v_result->'resulting_revision'
    );
    IF v_window.source_kind='s02_attack' THEN
      UPDATE gm_s02.receipts
         SET v5_combat_apply_result=jsonb_build_object(
           'contract_version','GM_OWNER_RESULT_V1','status','committed',
           'receipt_id',v_window.attack_receipt_id,
           'original_operation_id',v5_combat_operation_id,
           'attack_outcome','hit','attack_result',result,
           'combat_result',v_result->'combat_result',
           'deflect_missiles',v_result,
           'resulting_revision',v_result->'resulting_revision',
           'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
             'action','query_operation','retry_after_ms',0)
         )
       WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
         AND v5_combat_operation_id IS NOT NULL;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status=v_status,last_decision=p_decision,
           reduction_roll=v_reduction_roll,reduction_total=v_reduction,
           damage_after_reduction=v_damage_after,result=v_result,
           expected_revision=coalesce((v_result->>'resulting_revision')::bigint,v_encounter.revision),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
  END IF;

  IF p_decision IN ('catch','drop') THEN
    IF v_window.status<>'deflected' OR v_window.damage_after_reduction<>0
       OR NOT v_window.catchable OR NOT v_window.free_hand_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_CATCH_NOT_AVAILABLE');
    END IF;
    IF p_decision='catch' THEN
      UPDATE gm_combat.deflect_missile_windows_2014
         SET status='caught',caught=true,last_decision='catch',
             result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',true),
             updated_at=clock_timestamp()
       WHERE window_id=p_window_id;
      RETURN jsonb_build_object('status','caught','window_id',p_window_id,
        'missile_name',v_window.missile_name);
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status='resolved',last_decision='drop',
           result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',false),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status','resolved','window_id',p_window_id,'caught',false);
  END IF;

  -- The caught missile may be thrown as part of the same reaction. Range,
  -- target AC, cover, DEX/proficiency, attack roll, Ki and damage are server-owned.
  IF v_window.status<>'caught' OR NOT v_window.caught
     OR nullif(btrim(coalesce(p_throw_target_actor_id,'')),'') IS NULL
     OR p_throw_target_actor_id=v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_NOT_AVAILABLE');
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=p_throw_target_actor_id FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TARGET_INVALID');
  END IF;
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_window.encounter_id::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_GRID_REQUIRED');
  END IF;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_from_count,v_from_x,v_from_y,v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_to_count,v_to_x,v_to_y,v_to_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_throw_target_actor_id;
  IF coalesce(v_from_count,0)<>1 OR coalesce(v_to_count,0)<>1
     OR v_from_x IS NULL OR v_from_y IS NULL OR v_to_x IS NULL OR v_to_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_NOT_MAPPED');
  END IF;
  IF (v_monk.actor_type='player' AND lower(coalesce(v_from_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='player' AND lower(coalesce(v_to_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='npc' AND lower(coalesce(v_to_token->>'kind',''))='pc') THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_KIND_INVALID');
  END IF;
  v_from_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_monk.sheet_snapshot);
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_ACTOR_SIZE_UNKNOWN');
  END IF;
  v_gap_x:=greatest(0,v_from_x-(v_to_x+v_to_size-1),v_to_x-(v_from_x+v_from_size-1));
  v_gap_y:=greatest(0,v_from_y-(v_to_y+v_to_size-1),v_to_y-(v_from_y+v_from_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_OUT_OF_RANGE',
      'distance_ft',v_distance_ft,'normal_range_ft',20,'long_range_ft',60);
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room.id,v_window.encounter_id,v_member::text,p_throw_target_actor_id
  );
  IF v_cover->>'cover_level'='total' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOTAL_COVER');
  END IF;
  v_disadvantage:=v_distance_ft>20 OR gm_scene.dodge_attack_disadvantage_2014(
    v_room.id,v_window.encounter_id,p_throw_target_actor_id,v_member::text
  ) OR gm_scene.ranged_attack_close_hostile_disadvantage_2014(
    v_room.id,v_window.encounter_id,v_member::text
  );
  v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
    nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
  v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
  v_prof:=2+floor((v_level-1)::numeric/4)::integer;
  v_attack_bonus:=v_dex_mod+v_prof;
  v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_disadvantage THEN 1+floor(random()*20)::integer ELSE NULL END;
  v_natural:=CASE WHEN v_natural_b IS NULL THEN v_natural_a ELSE least(v_natural_a,v_natural_b) END;
  v_attack_total:=v_natural+v_dex_mod+v_prof;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice_sides:=CASE WHEN v_level>=17 THEN 10 WHEN v_level>=11 THEN 8
    WHEN v_level>=5 THEN 6 ELSE 4 END;
  v_dice_count:=CASE WHEN v_critical THEN 2 ELSE 1 END;
  IF v_hit THEN
    FOR v_i IN 1..v_dice_count LOOP
      v_reduction_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_reduction_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_reduction_roll);
    END LOOP;
    v_damage:=greatest(0,v_damage_sum+v_dex_mod);
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_NO_KI');
  END IF;
  v_ki_remaining:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_CHARACTER_MISSING'; END IF;
  v_new_ki_state:=jsonb_build_object('max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_SYNC_FAILED'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
      coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_APPROVED_SHEET_SYNC_FAILED'; END IF;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
      coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
      jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
        'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','damage','target_actor_id',p_throw_target_actor_id,
    'source_actor_id',v_member::text,'amount',v_damage,
    'damage_type',v_window.damage_type,'magical',v_window.magical
  ));
  v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
  v_key:='deflect-missiles:'||p_window_id::text||':throw';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||p_throw_target_actor_id,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
  PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBAT_APPLY_FAILED: %',v_result->>'error_code';
  END IF;
  v_result:=jsonb_build_object(
    'missile_name',v_window.missile_name,'target_actor_id',p_throw_target_actor_id,
    'attack_d20',CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END,
    'attack_total',v_attack_total,'attack_bonus',v_dex_mod+v_prof,
    'target_ac',v_target_ac,'distance_ft',v_distance_ft,
    'normal_range_ft',20,'long_range_ft',60,
    'disadvantage',v_disadvantage,'critical',v_critical,'hit',v_hit,
    'damage_dice_sides',v_dice_sides,'damage_dice',v_damage_dice,
    'damage',v_damage,'damage_type',v_window.damage_type,
    'ki_spent',1,'ki_remaining',v_ki_remaining,
    'combat_result',v_result
  );
  UPDATE gm_combat.deflect_missile_windows_2014
     SET status='thrown',last_decision='throw',result=coalesce(result,'{}'::jsonb)||jsonb_build_object('throw_result',v_result),
         updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status','thrown','window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) TO authenticated;

DO $patch_deflect_idempotency$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)'::regprocedure
  );
  v_old:=E'  IF p_decision IN (''deflect'',''pass'') THEN';
  v_new:=E'  IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL AND (\n'
    ||E'       (p_decision=''deflect'' AND v_window.status IN (''deflected'',''resolved''))\n'
    ||E'       OR (p_decision=''pass'' AND v_window.status=''passed'')\n'
    ||E'       OR (p_decision=''catch'' AND v_window.status=''caught'')\n'
    ||E'       OR (p_decision=''drop'' AND v_window.status=''resolved'')\n'
    ||E'       OR (p_decision=''throw'' AND v_window.status=''thrown'')) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''duplicate'',''window_id'',p_window_id,\n'
    ||E'      ''stage'',v_window.status,''result'',v_window.result);\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_IDEMPOTENCY_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_deflect_idempotency$;

NOTIFY pgrst,'reload schema';
COMMIT;
') THEN\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n        ''error_code'',''DEFLECT_MISSILES_ATTACK_CONTEXT_INVALID'');\n    END IF;\n    SELECT * INTO v_deflect_target FROM gm_combat.combatant_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_deflect_effect->>''target_actor_id'' FOR UPDATE;\n    IF FOUND AND v_deflect_target.actor_type=''player''\n       AND translate(lower(coalesce(v_deflect_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n       AND coalesce(v_deflect_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n       AND (v_deflect_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n       AND v_deflect_target.hit_points>0\n       AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_deflect_target.conditions,''[]''::jsonb)) c(value)\n         WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n           IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n      SELECT * INTO v_deflect_reaction FROM gm_combat.combatant_reaction_states\n       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n         AND actor_id=v_deflect_target.actor_id FOR UPDATE;\n      IF FOUND AND v_deflect_reaction.reaction_available THEN\n        v_deflect_catchable:=coalesce((v_deflect_effect #>> ''{missile_context,missile_catchable}'')::boolean,false);\n        IF jsonb_typeof(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n          SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n            INTO v_deflect_hands_used,v_deflect_two_handed\n            FROM jsonb_array_elements(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n        END IF;\n        v_deflect_window_id:=gen_random_uuid();\n        INSERT INTO gm_combat.deflect_missile_windows_2014(\n          window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n          source_idempotency_key,source_effect,incoming_damage,damage_type,magical,\n          weapon_name,missile_name,catchable,free_hand_available,expected_revision\n        ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_deflect_target.actor_id,\n          coalesce(v_deflect_effect->>''source_actor_id'',''gm:''||p_gm_user_id::text),''gm_effect'',\n          p_idempotency_key,v_deflect_effect,(v_deflect_effect->>''amount'')::integer,\n          lower(v_deflect_effect->>''damage_type''),coalesce((v_deflect_effect #>> ''{missile_context,magical}'')::boolean,false),\n          nullif(v_deflect_effect #>> ''{missile_context,weapon_name}'',''''),v_deflect_effect #>> ''{missile_context,missile_name}'',\n          v_deflect_catchable,(v_deflect_hands_used<2 AND NOT v_deflect_two_handed),p_expected_revision);\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window_id,\n          ''target_actor_id'',v_deflect_target.actor_id,\n          ''damage_held'',(v_deflect_effect->>''amount'')::integer,\n          ''missile_name'',v_deflect_effect #>> ''{missile_context,missile_name}'',\n          ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n            ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n      END IF;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PREFLIGHT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_combat_effects$;

-- Extend and patch the player S-02 weapon receipt owner without replacing newer
-- Extra Attack, Flurry, Sneak Attack, ammunition, and resource synchronization logic.
DO $patch_s02_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );

  v_old:='  v_new_ki_state jsonb;';
  v_new:=v_old||E'\n  v_deflect_triggered boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_free_hand boolean:=false;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_reaction_available boolean:=false;\n  v_deflect_monk_level integer:=0;\n  v_deflect_window_id uuid;\n  v_deflect_revision bigint;\n  v_deflect_pending jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT FOUND OR v_encounter.status<>''active''\n     OR v_encounter.created_by IS NULL THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_S02_ATTACK_ENCOUNTER_NOT_ACTIVE'');\n  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (SELECT 1 FROM gm_combat.deflect_missile_windows_2014 w\n      WHERE w.room_id=p_room_id AND w.encounter_id=p_encounter_id\n        AND w.status IN (''pending'',''deflected'',''caught'')\n        AND w.attack_receipt_id IS DISTINCT FROM p_receipt_id) THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'');\n  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF coalesce((v_attack->>''sneak_attack_applied'')::boolean,false) THEN';
  v_new:=E'  -- S-02 receipts contain only weapon attacks. A positive normal range therefore\n  -- identifies a ranged weapon attack (including a thrown weapon), not a spell attack.\n  IF v_hit AND NOT v_monk_flurry\n     AND coalesce(v_attack->>''range_normal_ft'','''') ~ ''^[1-9][0-9]*$''\n     AND v_target.actor_type=''player''\n     AND translate(lower(coalesce(v_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n     AND coalesce(v_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n     AND (v_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n     AND v_target.hit_points>0\n     AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n       WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n         IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n    SELECT reaction_available INTO v_deflect_reaction_available\n      FROM gm_combat.combatant_reaction_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_target.actor_id FOR UPDATE;\n    IF coalesce(v_deflect_reaction_available,false) THEN\n      v_deflect_monk_level:=(v_target.sheet_snapshot->>''level'')::integer;\n      v_deflect_catchable:=\n        (coalesce((v_attack->>''ammunition_required'')::boolean,false)\n          AND nullif(v_attack->>''ammunition_name'','''') IS NOT NULL)\n        OR coalesce((v_attack->>''thrown_attack'')::boolean,false)\n        OR lower(coalesce(v_attack->>''weapon_name'','''')) IN\n          (''dagger'',''hançer'',''handaxe'',''el baltası'',''light hammer'',''hafif çekiç'',\n           ''dart'',''ok'',''arrow'',''javelin'',''mızrak'',''spear'',''trident'',''üç dişli mızrak'',''net'',''ağ'');\n      IF jsonb_typeof(v_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n        SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n          INTO v_deflect_hands_used,v_deflect_two_handed\n          FROM jsonb_array_elements(v_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n      END IF;\n      v_deflect_free_hand:=(v_deflect_hands_used<2 AND NOT v_deflect_two_handed);\n      v_deflect_triggered:=true;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_TRIGGER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,';
  v_new:='    ''amount'',CASE WHEN v_hit AND NOT v_deflect_triggered THEN v_damage ELSE 0 END,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_HOLD_DAMAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  UPDATE gm_s02.receipts\n     SET v5_combat_applied_at=clock_timestamp(),\n         v5_combat_operation_id=p_operation_id,\n         v5_combat_apply_result=v_result\n   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;';
  v_new:=E'  IF v_deflect_triggered THEN\n    SELECT revision INTO v_deflect_revision FROM gm_combat.encounters\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;\n    v_deflect_window_id:=gen_random_uuid();\n    INSERT INTO gm_combat.deflect_missile_windows_2014(\n      window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n      attack_receipt_id,incoming_damage,damage_type,magical,weapon_name,missile_name,\n      catchable,free_hand_available,expected_revision\n    ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_target.actor_id,p_member_id::text,\n      ''s02_attack'',p_receipt_id,v_damage,v_damage_type,v_magical,\n      coalesce(v_attack->>''weapon_name'',''Menzilli silah''),\n      coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      v_deflect_catchable,v_deflect_free_hand,v_deflect_revision);\n    v_deflect_pending:=jsonb_build_object(\n      ''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n      ''receipt_id'',p_receipt_id,''window_id'',v_deflect_window_id,\n      ''attack_outcome'',''hit'',''attack_result'',v_attack,\n      ''damage_held'',v_damage,''target_actor_id'',v_target.actor_id,\n      ''target_name'',v_target.display_name,\n      ''missile_name'',coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n        ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n    UPDATE gm_s02.receipts\n       SET v5_combat_applied_at=clock_timestamp(),\n           v5_combat_operation_id=p_operation_id,\n           v5_combat_apply_result=v_deflect_pending\n     WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;\n    RETURN v_deflect_pending;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_attack$;

CREATE OR REPLACE FUNCTION public.s02_get_pending_deflect_missiles_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_targets jsonb:='[]'::jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status IN ('pending','deflected','caught')
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',actor_id,'name',display_name,'actor_type',actor_type,
      'armor_class',armor_class
    ) ORDER BY display_name),'[]'::jsonb)
    INTO v_targets
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id<>v_member::text AND hit_points>0;
  RETURN jsonb_build_object(
    'status',v_window.status,'window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),
      CASE WHEN v_window.attacker_actor_id LIKE 'gm:%' THEN 'Oyun Yöneticisi'
           ELSE 'Saldıran yaratık' END),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'weapon_name',v_window.weapon_name,'missile_name',v_window.missile_name,
    'catchable',v_window.catchable AND v_window.free_hand_available,
    'free_hand_available',v_window.free_hand_available,
    'reduction_roll',v_window.reduction_roll,'reduction_total',v_window.reduction_total,
    'damage_after_reduction',v_window.damage_after_reduction,
    'caught',v_window.caught,'result',v_window.result,
    'throw_targets',v_targets
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) TO authenticated;


CREATE OR REPLACE FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_attacker_size integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_attacker_token_count integer;
  v_hostile record;
  v_hostile_size integer;
  v_gap_x integer;
  v_gap_y integer;
BEGIN
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;
  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  IF NOT FOUND OR v_attacker.hit_points<=0 OR v_attacker.actor_type<>'player' THEN
    RETURN false;
  END IF;
  SELECT count(*),min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_attacker_token_count,v_attacker_x,v_attacker_y,v_attacker_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_attacker_actor_id;
  IF v_attacker_token_count<>1 OR v_attacker_x IS NULL OR v_attacker_y IS NULL
     OR lower(coalesce(v_attacker_token->>'kind',''))<>'pc' THEN
    RETURN false;
  END IF;
  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_attacker.sheet_snapshot);
  IF v_attacker_size IS NULL THEN RETURN false; END IF;

  FOR v_hostile IN
    SELECT c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot,
           count(*) token_count,
           min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END) token_x,
           min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END) token_y,
           min(lower(coalesce(e.value->>'kind',''))) token_kind
      FROM gm_combat.combatant_states c
      JOIN LATERAL jsonb_array_elements(v_scene.scene_json->'entities') e(value)
        ON e.value->>'actorId'=c.actor_id
     WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
       AND c.actor_id<>p_attacker_actor_id AND c.hit_points>0
       AND lower(coalesce(e.value->>'kind','')) IN ('enemy','ally','pc')
       AND c.actor_type IN ('player','npc')
     GROUP BY c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot
  LOOP
    IF v_hostile.token_count<>1 OR v_hostile.token_x IS NULL OR v_hostile.token_y IS NULL
       OR (v_hostile.actor_type='player' AND v_hostile.token_kind<>'pc')
       OR (v_hostile.actor_type='npc' AND v_hostile.token_kind='pc')
       OR v_hostile.token_kind<>'enemy' THEN
      CONTINUE;
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_hostile.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) THEN
      CONTINUE;
    END IF;
    v_hostile_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_hostile.actor_type,v_hostile.sheet_snapshot
    );
    IF v_hostile_size IS NULL THEN CONTINUE; END IF;
    v_gap_x:=greatest(0,v_attacker_x-(v_hostile.token_x+v_hostile_size-1),
      v_hostile.token_x-(v_attacker_x+v_attacker_size-1));
    v_gap_y:=greatest(0,v_attacker_y-(v_hostile.token_y+v_hostile_size-1),
      v_hostile.token_y-(v_attacker_y+v_attacker_size-1));
    IF greatest(v_gap_x,v_gap_y)*5<=5
       AND gm_scene.combatant_can_see_actor_2014(
         p_room_id,p_encounter_id,v_hostile.actor_id,p_attacker_actor_id
       ) THEN
      RETURN true;
    END IF;
  END LOOP;
  RETURN false;
END;
$fn$;
ALTER FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_resolve_deflect_missiles_2014(
  p_code text,
  p_invite text,
  p_window_id uuid,
  p_decision text,
  p_throw_target_actor_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_monk gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_character jsonb;
  v_new_ki_state jsonb;
  v_ki_remaining integer;
  v_level integer;
  v_dex integer;
  v_dex_mod integer;
  v_prof integer;
  v_reduction_roll integer;
  v_reduction integer;
  v_damage_after integer;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_status text;
  v_old_role text;
  v_old_deflect_window_id text;
  v_command_id uuid;
  v_operation_id uuid;
  v_request_id uuid;
  v_key text;
  v_digest text;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_count integer;
  v_to_count integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_from_size integer;
  v_to_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_cover jsonb;
  v_target_ac integer;
  v_disadvantage boolean:=false;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_dice_sides integer;
  v_dice_count integer;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_sum integer:=0;
  v_attack_bonus integer;
  v_attack_total integer;
  v_hit boolean:=false;
  v_critical boolean:=false;
  v_i integer;
  v_damage integer:=0;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('deflect','pass','catch','drop','throw') THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','DEFLECT_MISSILES_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_monk FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_monk.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_MONK_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_monk.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[3-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_PLAYER_BINDING_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 3 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_LEVEL_INVALID');
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_monk.conditions,'[]'::jsonb)) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
      IN ('incapacitated','unconscious','paralyzed','petrified','stunned')) THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_INCAPACITATED');
  END IF;

  IF p_decision IN ('deflect','pass') THEN
    IF v_window.status<>'pending' THEN
      IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
        RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
      END IF;
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_WINDOW_ALREADY_RESOLVED');
    END IF;
    IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_REVISION_CHANGED');
    END IF;
    IF p_decision='deflect' THEN
      SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text FOR UPDATE;
      IF NOT FOUND OR NOT v_reaction.reaction_available THEN
        RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_REACTION_UNAVAILABLE');
      END IF;
      v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
        nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
      v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
      v_reduction_roll:=1+floor(random()*10)::integer;
      v_reduction:=greatest(0,v_reduction_roll+v_dex_mod+v_level);
      v_damage_after:=greatest(0,v_window.incoming_damage-v_reduction);
    ELSE
      v_reduction_roll:=0;v_reduction:=0;v_damage_after:=v_window.incoming_damage;
    END IF;

    IF v_window.source_kind='s02_attack' THEN
      v_effect:=jsonb_build_object(
        'type','damage','target_actor_id',v_window.target_actor_id,
        'source_actor_id',v_window.attacker_actor_id,
        'amount',v_damage_after,'damage_type',v_window.damage_type,
        'magical',v_window.magical
      );
    ELSE
      v_effect:=(coalesce(v_window.source_effect,'{}'::jsonb) - 'missile_context')
        ||jsonb_build_object(
          'amount',v_damage_after,
          'magical',coalesce((v_window.source_effect #>> '{missile_context,magical}')::boolean,false)
        );
    END IF;
    v_effects:=jsonb_build_array(v_effect);
    v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
    v_key:='deflect-missiles:'||p_window_id::text||':damage';
    v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
    v_old_role:=current_setting('request.jwt.claim.role',true);
    PERFORM set_config('request.jwt.claim.role','service_role',true);
    v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
    PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
    v_result:=public.gm_v5_apply_combat_effects_v1(
      v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
      v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
      v_key,v_digest,v_effects
    );
    PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
    PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
    IF v_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_result;
    END IF;
    IF p_decision='deflect' THEN
      UPDATE gm_combat.combatant_reaction_states
         SET reaction_available=false,last_spent_at=clock_timestamp(),
             revision=revision+1,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text AND reaction_available=true;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_REACTION_ATOMIC_SPEND_FAILED'; END IF;
    END IF;

    v_status:=CASE WHEN p_decision='pass' THEN 'passed'
      WHEN v_damage_after=0 AND v_window.catchable AND v_window.free_hand_available THEN 'deflected'
      ELSE 'resolved' END;
    v_result:=jsonb_build_object(
      'decision',p_decision,'reduction_roll',v_reduction_roll,
      'reduction_total',v_reduction,'incoming_damage',v_window.incoming_damage,
      'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
      'reaction_spent',p_decision='deflect',
      'catch_available',v_status='deflected',
      'missile_name',v_window.missile_name,
      'combat_result',v_result,
      'resulting_revision',v_result->'resulting_revision'
    );
    IF v_window.source_kind='s02_attack' THEN
      UPDATE gm_s02.receipts
         SET v5_combat_apply_result=jsonb_build_object(
           'contract_version','GM_OWNER_RESULT_V1','status','committed',
           'receipt_id',v_window.attack_receipt_id,
           'original_operation_id',v5_combat_operation_id,
           'attack_outcome','hit','attack_result',result,
           'combat_result',v_result->'combat_result',
           'deflect_missiles',v_result,
           'resulting_revision',v_result->'resulting_revision',
           'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
             'action','query_operation','retry_after_ms',0)
         )
       WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
         AND v5_combat_operation_id IS NOT NULL;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status=v_status,last_decision=p_decision,
           reduction_roll=v_reduction_roll,reduction_total=v_reduction,
           damage_after_reduction=v_damage_after,result=v_result,
           expected_revision=coalesce((v_result->>'resulting_revision')::bigint,v_encounter.revision),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
  END IF;

  IF p_decision IN ('catch','drop') THEN
    IF v_window.status<>'deflected' OR v_window.damage_after_reduction<>0
       OR NOT v_window.catchable OR NOT v_window.free_hand_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_CATCH_NOT_AVAILABLE');
    END IF;
    IF p_decision='catch' THEN
      UPDATE gm_combat.deflect_missile_windows_2014
         SET status='caught',caught=true,last_decision='catch',
             result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',true),
             updated_at=clock_timestamp()
       WHERE window_id=p_window_id;
      RETURN jsonb_build_object('status','caught','window_id',p_window_id,
        'missile_name',v_window.missile_name);
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status='resolved',last_decision='drop',
           result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',false),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status','resolved','window_id',p_window_id,'caught',false);
  END IF;

  -- The caught missile may be thrown as part of the same reaction. Range,
  -- target AC, cover, DEX/proficiency, attack roll, Ki and damage are server-owned.
  IF v_window.status<>'caught' OR NOT v_window.caught
     OR nullif(btrim(coalesce(p_throw_target_actor_id,'')),'') IS NULL
     OR p_throw_target_actor_id=v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_NOT_AVAILABLE');
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=p_throw_target_actor_id FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TARGET_INVALID');
  END IF;
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_window.encounter_id::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_GRID_REQUIRED');
  END IF;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_from_count,v_from_x,v_from_y,v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_to_count,v_to_x,v_to_y,v_to_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_throw_target_actor_id;
  IF coalesce(v_from_count,0)<>1 OR coalesce(v_to_count,0)<>1
     OR v_from_x IS NULL OR v_from_y IS NULL OR v_to_x IS NULL OR v_to_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_NOT_MAPPED');
  END IF;
  IF (v_monk.actor_type='player' AND lower(coalesce(v_from_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='player' AND lower(coalesce(v_to_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='npc' AND lower(coalesce(v_to_token->>'kind',''))='pc') THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_KIND_INVALID');
  END IF;
  v_from_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_monk.sheet_snapshot);
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_ACTOR_SIZE_UNKNOWN');
  END IF;
  v_gap_x:=greatest(0,v_from_x-(v_to_x+v_to_size-1),v_to_x-(v_from_x+v_from_size-1));
  v_gap_y:=greatest(0,v_from_y-(v_to_y+v_to_size-1),v_to_y-(v_from_y+v_from_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_OUT_OF_RANGE',
      'distance_ft',v_distance_ft,'normal_range_ft',20,'long_range_ft',60);
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room.id,v_window.encounter_id,v_member::text,p_throw_target_actor_id
  );
  IF v_cover->>'cover_level'='total' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOTAL_COVER');
  END IF;
  v_disadvantage:=v_distance_ft>20 OR gm_scene.dodge_attack_disadvantage_2014(
    v_room.id,v_window.encounter_id,p_throw_target_actor_id,v_member::text
  ) OR gm_scene.ranged_attack_close_hostile_disadvantage_2014(
    v_room.id,v_window.encounter_id,v_member::text
  );
  v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
    nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
  v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
  v_prof:=2+floor((v_level-1)::numeric/4)::integer;
  v_attack_bonus:=v_dex_mod+v_prof;
  v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_disadvantage THEN 1+floor(random()*20)::integer ELSE NULL END;
  v_natural:=CASE WHEN v_natural_b IS NULL THEN v_natural_a ELSE least(v_natural_a,v_natural_b) END;
  v_attack_total:=v_natural+v_dex_mod+v_prof;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice_sides:=CASE WHEN v_level>=17 THEN 10 WHEN v_level>=11 THEN 8
    WHEN v_level>=5 THEN 6 ELSE 4 END;
  v_dice_count:=CASE WHEN v_critical THEN 2 ELSE 1 END;
  IF v_hit THEN
    FOR v_i IN 1..v_dice_count LOOP
      v_reduction_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_reduction_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_reduction_roll);
    END LOOP;
    v_damage:=greatest(0,v_damage_sum+v_dex_mod);
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_NO_KI');
  END IF;
  v_ki_remaining:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_CHARACTER_MISSING'; END IF;
  v_new_ki_state:=jsonb_build_object('max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_SYNC_FAILED'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
      coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_APPROVED_SHEET_SYNC_FAILED'; END IF;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
      coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
      jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
        'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','damage','target_actor_id',p_throw_target_actor_id,
    'source_actor_id',v_member::text,'amount',v_damage,
    'damage_type',v_window.damage_type,'magical',v_window.magical
  ));
  v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
  v_key:='deflect-missiles:'||p_window_id::text||':throw';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||p_throw_target_actor_id,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
  PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBAT_APPLY_FAILED: %',v_result->>'error_code';
  END IF;
  v_result:=jsonb_build_object(
    'missile_name',v_window.missile_name,'target_actor_id',p_throw_target_actor_id,
    'attack_d20',CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END,
    'attack_total',v_attack_total,'attack_bonus',v_dex_mod+v_prof,
    'target_ac',v_target_ac,'distance_ft',v_distance_ft,
    'normal_range_ft',20,'long_range_ft',60,
    'disadvantage',v_disadvantage,'critical',v_critical,'hit',v_hit,
    'damage_dice_sides',v_dice_sides,'damage_dice',v_damage_dice,
    'damage',v_damage,'damage_type',v_window.damage_type,
    'ki_spent',1,'ki_remaining',v_ki_remaining,
    'combat_result',v_result
  );
  UPDATE gm_combat.deflect_missile_windows_2014
     SET status='thrown',last_decision='throw',result=coalesce(result,'{}'::jsonb)||jsonb_build_object('throw_result',v_result),
         updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status','thrown','window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) TO authenticated;

DO $patch_deflect_idempotency$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)'::regprocedure
  );
  v_old:=E'  IF p_decision IN (''deflect'',''pass'') THEN';
  v_new:=E'  IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL AND (\n'
    ||E'       (p_decision=''deflect'' AND v_window.status IN (''deflected'',''resolved''))\n'
    ||E'       OR (p_decision=''pass'' AND v_window.status=''passed'')\n'
    ||E'       OR (p_decision=''catch'' AND v_window.status=''caught'')\n'
    ||E'       OR (p_decision=''drop'' AND v_window.status=''resolved'')\n'
    ||E'       OR (p_decision=''throw'' AND v_window.status=''thrown'')) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''duplicate'',''window_id'',p_window_id,\n'
    ||E'      ''stage'',v_window.status,''result'',v_window.result);\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_IDEMPOTENCY_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_deflect_idempotency$;

NOTIFY pgrst,'reload schema';
COMMIT;

  ),
  catchable boolean NOT NULL DEFAULT false,
  free_hand_available boolean NOT NULL DEFAULT false,
  expected_revision bigint NOT NULL CHECK (expected_revision >= 1),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','deflected','caught','passed','resolved','thrown')),
  reduction_roll integer CHECK (reduction_roll BETWEEN 0 AND 10),
  reduction_total integer CHECK (reduction_total >= 0),
  damage_after_reduction integer CHECK (damage_after_reduction BETWEEN 0 AND 99999),
  caught boolean NOT NULL DEFAULT false,
  last_decision text,
  result jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT deflect_missile_encounter_fk
    FOREIGN KEY (encounter_id)
    REFERENCES gm_combat.encounters(encounter_id) ON DELETE CASCADE
);

CREATE UNIQUE INDEX deflect_missile_receipt_unique_2014
  ON gm_combat.deflect_missile_windows_2014(attack_receipt_id)
  WHERE attack_receipt_id IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_effect_key_unique_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,source_idempotency_key)
  WHERE source_idempotency_key IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_one_open_window_2014
  ON gm_combat.deflect_missile_windows_2014(encounter_id)
  WHERE status IN ('pending','deflected','caught');
CREATE INDEX deflect_missile_target_pending_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,target_actor_id,status,created_at DESC);

ALTER TABLE gm_combat.deflect_missile_windows_2014 OWNER TO postgres;
ALTER TABLE gm_combat.deflect_missile_windows_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.deflect_missile_windows_2014 FROM PUBLIC,anon,authenticated,service_role;
COMMENT ON TABLE gm_combat.deflect_missile_windows_2014 IS
  'Server-owned D&D 5e 2014 Deflect Missiles reaction window. Damage is held until the target Monk resolves the reaction.';

-- Extend the generic V5 damage-owner path for explicitly identified GM/NPC ranged-weapon hits.
-- Existing untagged damage remains unchanged; generic damage is never guessed to be an attack.
DO $patch_combat_effects$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
  );

  v_old:='  v_now timestamptz := clock_timestamp();';
  v_new:=v_old||E'\n  v_deflect_effect jsonb;\n  v_deflect_target gm_combat.combatant_states%ROWTYPE;\n  v_deflect_reaction gm_combat.combatant_reaction_states%ROWTYPE;\n  v_deflect_window gm_combat.deflect_missile_windows_2014%ROWTYPE;\n  v_deflect_level integer;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_window_id uuid;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT EXISTS (SELECT 1 FROM gm_combat.combatant_states WHERE encounter_id=p_encounter_id) THEN\n    RAISE EXCEPTION ''V5_COMBATANT_STATE_NOT_SEEDED'';\n  END IF;';
  v_new:=E'  SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n   WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n     AND status IN (''pending'',''deflected'',''caught'') FOR UPDATE;\n  IF FOUND AND current_setting(''gm_combat.deflect_window_id'',true) IS DISTINCT FROM v_deflect_window.window_id::text\n     AND v_deflect_window.source_idempotency_key IS DISTINCT FROM p_idempotency_key THEN\n    RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n      ''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'',''window_id'',v_deflect_window.window_id);\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PENDING_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- GM ranged-reaction source-key replay must happen before the encounter
  -- revision guard because resolving the defender's reaction advances it.
  v_old:=E'  SELECT * INTO v_encounter FROM gm_combat.encounters\n   WHERE encounter_id=p_encounter_id AND room_id=p_room_id\n   FOR UPDATE;';
  v_new:=E'  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n'
    ||E'    SELECT value INTO v_deflect_effect FROM jsonb_array_elements(p_effects)\n'
    ||E'     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon'' LIMIT 1;\n'
    ||E'    IF v_deflect_effect IS NOT NULL THEN\n'
    ||E'      SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n'
    ||E'       WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n'
    ||E'      IF FOUND THEN\n'
    ||E'        IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n'
    ||E'           OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n'
    ||E'            ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n'
    ||E'        END IF;\n'
    ||E'        IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n'
    ||E'            ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'            ''target_actor_id'',v_deflect_window.target_actor_id,\n'
    ||E'            ''damage_held'',v_deflect_window.incoming_damage,''stage'',v_deflect_window.status);\n'
    ||E'        END IF;\n'
    ||E'        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n'
    ||E'          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'          ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n'
    ||E'      END IF;\n'
    ||E'    END IF;\n'
    ||E'  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_GM_REPLAY_EARLY_LOOKUP_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  FOR v_effect IN SELECT value FROM jsonb_array_elements(p_effects)\n  LOOP';
  v_new:=E'  -- A GM/NPC ranged-weapon hit must be tagged explicitly by the attack resolver.\n  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n    SELECT value INTO v_deflect_effect\n      FROM jsonb_array_elements(p_effects)\n     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon''\n     LIMIT 1;\n  END IF;\n  IF v_deflect_effect IS NOT NULL THEN\n    SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n     WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n    IF FOUND THEN\n      IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n         OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n          ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n      END IF;\n      IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n          ''target_actor_id'',v_deflect_window.target_actor_id,\n          ''damage_held'',v_deflect_window.incoming_damage,\n          ''stage'',v_deflect_window.status);\n      END IF;\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n        ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n        ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n    END IF;\n    IF jsonb_array_length(p_effects)<>1\n       OR coalesce(v_deflect_effect #>> ''{missile_context,missile_name}'','''')='''' THEN\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n        ''error_code'',''DEFLECT_MISSILES_ATTACK_CONTEXT_INVALID'');\n    END IF;\n    SELECT * INTO v_deflect_target FROM gm_combat.combatant_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_deflect_effect->>''target_actor_id'' FOR UPDATE;\n    IF FOUND AND v_deflect_target.actor_type=''player''\n       AND translate(lower(coalesce(v_deflect_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n       AND coalesce(v_deflect_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n       AND (v_deflect_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n       AND v_deflect_target.hit_points>0\n       AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_deflect_target.conditions,''[]''::jsonb)) c(value)\n         WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n           IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n      SELECT * INTO v_deflect_reaction FROM gm_combat.combatant_reaction_states\n       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n         AND actor_id=v_deflect_target.actor_id FOR UPDATE;\n      IF FOUND AND v_deflect_reaction.reaction_available THEN\n        v_deflect_catchable:=coalesce((v_deflect_effect #>> ''{missile_context,missile_catchable}'')::boolean,false);\n        IF jsonb_typeof(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n          SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n            INTO v_deflect_hands_used,v_deflect_two_handed\n            FROM jsonb_array_elements(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n        END IF;\n        v_deflect_window_id:=gen_random_uuid();\n        INSERT INTO gm_combat.deflect_missile_windows_2014(\n          window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n          source_idempotency_key,source_effect,incoming_damage,damage_type,magical,\n          weapon_name,missile_name,catchable,free_hand_available,expected_revision\n        ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_deflect_target.actor_id,\n          coalesce(v_deflect_effect->>''source_actor_id'',''gm:''||p_gm_user_id::text),''gm_effect'',\n          p_idempotency_key,v_deflect_effect,(v_deflect_effect->>''amount'')::integer,\n          lower(v_deflect_effect->>''damage_type''),coalesce((v_deflect_effect #>> ''{missile_context,magical}'')::boolean,false),\n          nullif(v_deflect_effect #>> ''{missile_context,weapon_name}'',''''),v_deflect_effect #>> ''{missile_context,missile_name}'',\n          v_deflect_catchable,(v_deflect_hands_used<2 AND NOT v_deflect_two_handed),p_expected_revision);\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window_id,\n          ''target_actor_id'',v_deflect_target.actor_id,\n          ''damage_held'',(v_deflect_effect->>''amount'')::integer,\n          ''missile_name'',v_deflect_effect #>> ''{missile_context,missile_name}'',\n          ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n            ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n      END IF;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PREFLIGHT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_combat_effects$;

-- Extend and patch the player S-02 weapon receipt owner without replacing newer
-- Extra Attack, Flurry, Sneak Attack, ammunition, and resource synchronization logic.
DO $patch_s02_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );

  v_old:='  v_new_ki_state jsonb;';
  v_new:=v_old||E'\n  v_deflect_triggered boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_free_hand boolean:=false;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_reaction_available boolean:=false;\n  v_deflect_monk_level integer:=0;\n  v_deflect_window_id uuid;\n  v_deflect_revision bigint;\n  v_deflect_pending jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT FOUND OR v_encounter.status<>''active''\n     OR v_encounter.created_by IS NULL THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_S02_ATTACK_ENCOUNTER_NOT_ACTIVE'');\n  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (SELECT 1 FROM gm_combat.deflect_missile_windows_2014 w\n      WHERE w.room_id=p_room_id AND w.encounter_id=p_encounter_id\n        AND w.status IN (''pending'',''deflected'',''caught'')\n        AND w.attack_receipt_id IS DISTINCT FROM p_receipt_id) THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'');\n  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF coalesce((v_attack->>''sneak_attack_applied'')::boolean,false) THEN';
  v_new:=E'  -- S-02 receipts contain only weapon attacks. A positive normal range therefore\n  -- identifies a ranged weapon attack (including a thrown weapon), not a spell attack.\n  IF v_hit AND NOT v_monk_flurry\n     AND coalesce(v_attack->>''range_normal_ft'','''') ~ ''^[1-9][0-9]*$''\n     AND v_target.actor_type=''player''\n     AND translate(lower(coalesce(v_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n     AND coalesce(v_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n     AND (v_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n     AND v_target.hit_points>0\n     AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n       WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n         IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n    SELECT reaction_available INTO v_deflect_reaction_available\n      FROM gm_combat.combatant_reaction_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_target.actor_id FOR UPDATE;\n    IF coalesce(v_deflect_reaction_available,false) THEN\n      v_deflect_monk_level:=(v_target.sheet_snapshot->>''level'')::integer;\n      v_deflect_catchable:=\n        (coalesce((v_attack->>''ammunition_required'')::boolean,false)\n          AND nullif(v_attack->>''ammunition_name'','''') IS NOT NULL)\n        OR coalesce((v_attack->>''thrown_attack'')::boolean,false)\n        OR lower(coalesce(v_attack->>''weapon_name'','''')) IN\n          (''dagger'',''hançer'',''handaxe'',''el baltası'',''light hammer'',''hafif çekiç'',\n           ''dart'',''ok'',''arrow'',''javelin'',''mızrak'',''spear'',''trident'',''üç dişli mızrak'',''net'',''ağ'');\n      IF jsonb_typeof(v_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n        SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n          INTO v_deflect_hands_used,v_deflect_two_handed\n          FROM jsonb_array_elements(v_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n      END IF;\n      v_deflect_free_hand:=(v_deflect_hands_used<2 AND NOT v_deflect_two_handed);\n      v_deflect_triggered:=true;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_TRIGGER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,';
  v_new:='    ''amount'',CASE WHEN v_hit AND NOT v_deflect_triggered THEN v_damage ELSE 0 END,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_HOLD_DAMAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  UPDATE gm_s02.receipts\n     SET v5_combat_applied_at=clock_timestamp(),\n         v5_combat_operation_id=p_operation_id,\n         v5_combat_apply_result=v_result\n   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;';
  v_new:=E'  IF v_deflect_triggered THEN\n    SELECT revision INTO v_deflect_revision FROM gm_combat.encounters\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;\n    v_deflect_window_id:=gen_random_uuid();\n    INSERT INTO gm_combat.deflect_missile_windows_2014(\n      window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n      attack_receipt_id,incoming_damage,damage_type,magical,weapon_name,missile_name,\n      catchable,free_hand_available,expected_revision\n    ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_target.actor_id,p_member_id::text,\n      ''s02_attack'',p_receipt_id,v_damage,v_damage_type,v_magical,\n      coalesce(v_attack->>''weapon_name'',''Menzilli silah''),\n      coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      v_deflect_catchable,v_deflect_free_hand,v_deflect_revision);\n    v_deflect_pending:=jsonb_build_object(\n      ''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n      ''receipt_id'',p_receipt_id,''window_id'',v_deflect_window_id,\n      ''attack_outcome'',''hit'',''attack_result'',v_attack,\n      ''damage_held'',v_damage,''target_actor_id'',v_target.actor_id,\n      ''target_name'',v_target.display_name,\n      ''missile_name'',coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n        ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n    UPDATE gm_s02.receipts\n       SET v5_combat_applied_at=clock_timestamp(),\n           v5_combat_operation_id=p_operation_id,\n           v5_combat_apply_result=v_deflect_pending\n     WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;\n    RETURN v_deflect_pending;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_attack$;

CREATE OR REPLACE FUNCTION public.s02_get_pending_deflect_missiles_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_targets jsonb:='[]'::jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status IN ('pending','deflected','caught')
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',actor_id,'name',display_name,'actor_type',actor_type,
      'armor_class',armor_class
    ) ORDER BY display_name),'[]'::jsonb)
    INTO v_targets
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id<>v_member::text AND hit_points>0;
  RETURN jsonb_build_object(
    'status',v_window.status,'window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),
      CASE WHEN v_window.attacker_actor_id LIKE 'gm:%' THEN 'Oyun Yöneticisi'
           ELSE 'Saldıran yaratık' END),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'weapon_name',v_window.weapon_name,'missile_name',v_window.missile_name,
    'catchable',v_window.catchable AND v_window.free_hand_available,
    'free_hand_available',v_window.free_hand_available,
    'reduction_roll',v_window.reduction_roll,'reduction_total',v_window.reduction_total,
    'damage_after_reduction',v_window.damage_after_reduction,
    'caught',v_window.caught,'result',v_window.result,
    'throw_targets',v_targets
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) TO authenticated;


CREATE OR REPLACE FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_attacker_size integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_attacker_token_count integer;
  v_hostile record;
  v_hostile_size integer;
  v_gap_x integer;
  v_gap_y integer;
BEGIN
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;
  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  IF NOT FOUND OR v_attacker.hit_points<=0 OR v_attacker.actor_type<>'player' THEN
    RETURN false;
  END IF;
  SELECT count(*),min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_attacker_token_count,v_attacker_x,v_attacker_y,v_attacker_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_attacker_actor_id;
  IF v_attacker_token_count<>1 OR v_attacker_x IS NULL OR v_attacker_y IS NULL
     OR lower(coalesce(v_attacker_token->>'kind',''))<>'pc' THEN
    RETURN false;
  END IF;
  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_attacker.sheet_snapshot);
  IF v_attacker_size IS NULL THEN RETURN false; END IF;

  FOR v_hostile IN
    SELECT c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot,
           count(*) token_count,
           min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END) token_x,
           min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END) token_y,
           min(lower(coalesce(e.value->>'kind',''))) token_kind
      FROM gm_combat.combatant_states c
      JOIN LATERAL jsonb_array_elements(v_scene.scene_json->'entities') e(value)
        ON e.value->>'actorId'=c.actor_id
     WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
       AND c.actor_id<>p_attacker_actor_id AND c.hit_points>0
       AND lower(coalesce(e.value->>'kind','')) IN ('enemy','ally','pc')
       AND c.actor_type IN ('player','npc')
     GROUP BY c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot
  LOOP
    IF v_hostile.token_count<>1 OR v_hostile.token_x IS NULL OR v_hostile.token_y IS NULL
       OR (v_hostile.actor_type='player' AND v_hostile.token_kind<>'pc')
       OR (v_hostile.actor_type='npc' AND v_hostile.token_kind='pc')
       OR v_hostile.token_kind<>'enemy' THEN
      CONTINUE;
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_hostile.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) THEN
      CONTINUE;
    END IF;
    v_hostile_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_hostile.actor_type,v_hostile.sheet_snapshot
    );
    IF v_hostile_size IS NULL THEN CONTINUE; END IF;
    v_gap_x:=greatest(0,v_attacker_x-(v_hostile.token_x+v_hostile_size-1),
      v_hostile.token_x-(v_attacker_x+v_attacker_size-1));
    v_gap_y:=greatest(0,v_attacker_y-(v_hostile.token_y+v_hostile_size-1),
      v_hostile.token_y-(v_attacker_y+v_attacker_size-1));
    IF greatest(v_gap_x,v_gap_y)*5<=5
       AND gm_scene.combatant_can_see_actor_2014(
         p_room_id,p_encounter_id,v_hostile.actor_id,p_attacker_actor_id
       ) THEN
      RETURN true;
    END IF;
  END LOOP;
  RETURN false;
END;
$fn$;
ALTER FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_resolve_deflect_missiles_2014(
  p_code text,
  p_invite text,
  p_window_id uuid,
  p_decision text,
  p_throw_target_actor_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_monk gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_character jsonb;
  v_new_ki_state jsonb;
  v_ki_remaining integer;
  v_level integer;
  v_dex integer;
  v_dex_mod integer;
  v_prof integer;
  v_reduction_roll integer;
  v_reduction integer;
  v_damage_after integer;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_status text;
  v_old_role text;
  v_old_deflect_window_id text;
  v_command_id uuid;
  v_operation_id uuid;
  v_request_id uuid;
  v_key text;
  v_digest text;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_count integer;
  v_to_count integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_from_size integer;
  v_to_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_cover jsonb;
  v_target_ac integer;
  v_disadvantage boolean:=false;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_dice_sides integer;
  v_dice_count integer;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_sum integer:=0;
  v_attack_bonus integer;
  v_attack_total integer;
  v_hit boolean:=false;
  v_critical boolean:=false;
  v_i integer;
  v_damage integer:=0;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('deflect','pass','catch','drop','throw') THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','DEFLECT_MISSILES_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_monk FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_monk.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_MONK_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_monk.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[3-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_PLAYER_BINDING_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 3 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_LEVEL_INVALID');
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_monk.conditions,'[]'::jsonb)) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
      IN ('incapacitated','unconscious','paralyzed','petrified','stunned')) THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_INCAPACITATED');
  END IF;

  IF p_decision IN ('deflect','pass') THEN
    IF v_window.status<>'pending' THEN
      IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
        RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
      END IF;
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_WINDOW_ALREADY_RESOLVED');
    END IF;
    IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_REVISION_CHANGED');
    END IF;
    IF p_decision='deflect' THEN
      SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text FOR UPDATE;
      IF NOT FOUND OR NOT v_reaction.reaction_available THEN
        RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_REACTION_UNAVAILABLE');
      END IF;
      v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
        nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
      v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
      v_reduction_roll:=1+floor(random()*10)::integer;
      v_reduction:=greatest(0,v_reduction_roll+v_dex_mod+v_level);
      v_damage_after:=greatest(0,v_window.incoming_damage-v_reduction);
    ELSE
      v_reduction_roll:=0;v_reduction:=0;v_damage_after:=v_window.incoming_damage;
    END IF;

    IF v_window.source_kind='s02_attack' THEN
      v_effect:=jsonb_build_object(
        'type','damage','target_actor_id',v_window.target_actor_id,
        'source_actor_id',v_window.attacker_actor_id,
        'amount',v_damage_after,'damage_type',v_window.damage_type,
        'magical',v_window.magical
      );
    ELSE
      v_effect:=(coalesce(v_window.source_effect,'{}'::jsonb) - 'missile_context')
        ||jsonb_build_object(
          'amount',v_damage_after,
          'magical',coalesce((v_window.source_effect #>> '{missile_context,magical}')::boolean,false)
        );
    END IF;
    v_effects:=jsonb_build_array(v_effect);
    v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
    v_key:='deflect-missiles:'||p_window_id::text||':damage';
    v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
    v_old_role:=current_setting('request.jwt.claim.role',true);
    PERFORM set_config('request.jwt.claim.role','service_role',true);
    v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
    PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
    v_result:=public.gm_v5_apply_combat_effects_v1(
      v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
      v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
      v_key,v_digest,v_effects
    );
    PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
    PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
    IF v_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_result;
    END IF;
    IF p_decision='deflect' THEN
      UPDATE gm_combat.combatant_reaction_states
         SET reaction_available=false,last_spent_at=clock_timestamp(),
             revision=revision+1,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text AND reaction_available=true;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_REACTION_ATOMIC_SPEND_FAILED'; END IF;
    END IF;

    v_status:=CASE WHEN p_decision='pass' THEN 'passed'
      WHEN v_damage_after=0 AND v_window.catchable AND v_window.free_hand_available THEN 'deflected'
      ELSE 'resolved' END;
    v_result:=jsonb_build_object(
      'decision',p_decision,'reduction_roll',v_reduction_roll,
      'reduction_total',v_reduction,'incoming_damage',v_window.incoming_damage,
      'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
      'reaction_spent',p_decision='deflect',
      'catch_available',v_status='deflected',
      'missile_name',v_window.missile_name,
      'combat_result',v_result,
      'resulting_revision',v_result->'resulting_revision'
    );
    IF v_window.source_kind='s02_attack' THEN
      UPDATE gm_s02.receipts
         SET v5_combat_apply_result=jsonb_build_object(
           'contract_version','GM_OWNER_RESULT_V1','status','committed',
           'receipt_id',v_window.attack_receipt_id,
           'original_operation_id',v5_combat_operation_id,
           'attack_outcome','hit','attack_result',result,
           'combat_result',v_result->'combat_result',
           'deflect_missiles',v_result,
           'resulting_revision',v_result->'resulting_revision',
           'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
             'action','query_operation','retry_after_ms',0)
         )
       WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
         AND v5_combat_operation_id IS NOT NULL;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status=v_status,last_decision=p_decision,
           reduction_roll=v_reduction_roll,reduction_total=v_reduction,
           damage_after_reduction=v_damage_after,result=v_result,
           expected_revision=coalesce((v_result->>'resulting_revision')::bigint,v_encounter.revision),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
  END IF;

  IF p_decision IN ('catch','drop') THEN
    IF v_window.status<>'deflected' OR v_window.damage_after_reduction<>0
       OR NOT v_window.catchable OR NOT v_window.free_hand_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_CATCH_NOT_AVAILABLE');
    END IF;
    IF p_decision='catch' THEN
      UPDATE gm_combat.deflect_missile_windows_2014
         SET status='caught',caught=true,last_decision='catch',
             result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',true),
             updated_at=clock_timestamp()
       WHERE window_id=p_window_id;
      RETURN jsonb_build_object('status','caught','window_id',p_window_id,
        'missile_name',v_window.missile_name);
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status='resolved',last_decision='drop',
           result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',false),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status','resolved','window_id',p_window_id,'caught',false);
  END IF;

  -- The caught missile may be thrown as part of the same reaction. Range,
  -- target AC, cover, DEX/proficiency, attack roll, Ki and damage are server-owned.
  IF v_window.status<>'caught' OR NOT v_window.caught
     OR nullif(btrim(coalesce(p_throw_target_actor_id,'')),'') IS NULL
     OR p_throw_target_actor_id=v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_NOT_AVAILABLE');
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=p_throw_target_actor_id FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TARGET_INVALID');
  END IF;
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_window.encounter_id::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_GRID_REQUIRED');
  END IF;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_from_count,v_from_x,v_from_y,v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_to_count,v_to_x,v_to_y,v_to_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_throw_target_actor_id;
  IF coalesce(v_from_count,0)<>1 OR coalesce(v_to_count,0)<>1
     OR v_from_x IS NULL OR v_from_y IS NULL OR v_to_x IS NULL OR v_to_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_NOT_MAPPED');
  END IF;
  IF (v_monk.actor_type='player' AND lower(coalesce(v_from_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='player' AND lower(coalesce(v_to_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='npc' AND lower(coalesce(v_to_token->>'kind',''))='pc') THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_KIND_INVALID');
  END IF;
  v_from_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_monk.sheet_snapshot);
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_ACTOR_SIZE_UNKNOWN');
  END IF;
  v_gap_x:=greatest(0,v_from_x-(v_to_x+v_to_size-1),v_to_x-(v_from_x+v_from_size-1));
  v_gap_y:=greatest(0,v_from_y-(v_to_y+v_to_size-1),v_to_y-(v_from_y+v_from_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_OUT_OF_RANGE',
      'distance_ft',v_distance_ft,'normal_range_ft',20,'long_range_ft',60);
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room.id,v_window.encounter_id,v_member::text,p_throw_target_actor_id
  );
  IF v_cover->>'cover_level'='total' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOTAL_COVER');
  END IF;
  v_disadvantage:=v_distance_ft>20 OR gm_scene.dodge_attack_disadvantage_2014(
    v_room.id,v_window.encounter_id,p_throw_target_actor_id,v_member::text
  ) OR gm_scene.ranged_attack_close_hostile_disadvantage_2014(
    v_room.id,v_window.encounter_id,v_member::text
  );
  v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
    nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
  v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
  v_prof:=2+floor((v_level-1)::numeric/4)::integer;
  v_attack_bonus:=v_dex_mod+v_prof;
  v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_disadvantage THEN 1+floor(random()*20)::integer ELSE NULL END;
  v_natural:=CASE WHEN v_natural_b IS NULL THEN v_natural_a ELSE least(v_natural_a,v_natural_b) END;
  v_attack_total:=v_natural+v_dex_mod+v_prof;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice_sides:=CASE WHEN v_level>=17 THEN 10 WHEN v_level>=11 THEN 8
    WHEN v_level>=5 THEN 6 ELSE 4 END;
  v_dice_count:=CASE WHEN v_critical THEN 2 ELSE 1 END;
  IF v_hit THEN
    FOR v_i IN 1..v_dice_count LOOP
      v_reduction_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_reduction_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_reduction_roll);
    END LOOP;
    v_damage:=greatest(0,v_damage_sum+v_dex_mod);
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_NO_KI');
  END IF;
  v_ki_remaining:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_CHARACTER_MISSING'; END IF;
  v_new_ki_state:=jsonb_build_object('max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_SYNC_FAILED'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
      coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_APPROVED_SHEET_SYNC_FAILED'; END IF;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
      coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
      jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
        'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','damage','target_actor_id',p_throw_target_actor_id,
    'source_actor_id',v_member::text,'amount',v_damage,
    'damage_type',v_window.damage_type,'magical',v_window.magical
  ));
  v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
  v_key:='deflect-missiles:'||p_window_id::text||':throw';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||p_throw_target_actor_id,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
  PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBAT_APPLY_FAILED: %',v_result->>'error_code';
  END IF;
  v_result:=jsonb_build_object(
    'missile_name',v_window.missile_name,'target_actor_id',p_throw_target_actor_id,
    'attack_d20',CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END,
    'attack_total',v_attack_total,'attack_bonus',v_dex_mod+v_prof,
    'target_ac',v_target_ac,'distance_ft',v_distance_ft,
    'normal_range_ft',20,'long_range_ft',60,
    'disadvantage',v_disadvantage,'critical',v_critical,'hit',v_hit,
    'damage_dice_sides',v_dice_sides,'damage_dice',v_damage_dice,
    'damage',v_damage,'damage_type',v_window.damage_type,
    'ki_spent',1,'ki_remaining',v_ki_remaining,
    'combat_result',v_result
  );
  UPDATE gm_combat.deflect_missile_windows_2014
     SET status='thrown',last_decision='throw',result=coalesce(result,'{}'::jsonb)||jsonb_build_object('throw_result',v_result),
         updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status','thrown','window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) TO authenticated;

DO $patch_deflect_idempotency$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)'::regprocedure
  );
  v_old:=E'  IF p_decision IN (''deflect'',''pass'') THEN';
  v_new:=E'  IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL AND (\n'
    ||E'       (p_decision=''deflect'' AND v_window.status IN (''deflected'',''resolved''))\n'
    ||E'       OR (p_decision=''pass'' AND v_window.status=''passed'')\n'
    ||E'       OR (p_decision=''catch'' AND v_window.status=''caught'')\n'
    ||E'       OR (p_decision=''drop'' AND v_window.status=''resolved'')\n'
    ||E'       OR (p_decision=''throw'' AND v_window.status=''thrown'')) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''duplicate'',''window_id'',p_window_id,\n'
    ||E'      ''stage'',v_window.status,''result'',v_window.result);\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_IDEMPOTENCY_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_deflect_idempotency$;

NOTIFY pgrst,'reload schema';
COMMIT;
' THEN\n        RAISE EXCEPTION ''DEFLECT_MISSILES_ATTACK_DAMAGE_DIE_INVALID'';\n      END IF;\n      IF jsonb_typeof(v_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n        SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n          INTO v_deflect_hands_used,v_deflect_two_handed\n          FROM jsonb_array_elements(v_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n      END IF;\n      v_deflect_free_hand:=(v_deflect_hands_used<2 AND NOT v_deflect_two_handed);\n      v_deflect_triggered:=true;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_TRIGGER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,';
  v_new:='    ''amount'',CASE WHEN v_hit AND NOT v_deflect_triggered THEN v_damage ELSE 0 END,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_HOLD_DAMAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  UPDATE gm_s02.receipts\n     SET v5_combat_applied_at=clock_timestamp(),\n         v5_combat_operation_id=p_operation_id,\n         v5_combat_apply_result=v_result\n   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;';
  v_new:=E'  IF v_deflect_triggered THEN\n    SELECT revision INTO v_deflect_revision FROM gm_combat.encounters\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;\n    v_deflect_window_id:=gen_random_uuid();\n    INSERT INTO gm_combat.deflect_missile_windows_2014(\n      window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n      attack_receipt_id,incoming_damage,damage_type,magical,weapon_name,missile_name,\n      catchable,free_hand_available,expected_revision\n    ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_target.actor_id,p_member_id::text,\n      ''s02_attack'',p_receipt_id,v_damage,v_damage_type,v_magical,\n      coalesce(v_attack->>''weapon_name'',''Menzilli silah''),\n      coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      v_deflect_catchable,v_deflect_free_hand,v_deflect_revision);\n    v_deflect_pending:=jsonb_build_object(\n      ''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n      ''receipt_id'',p_receipt_id,''window_id'',v_deflect_window_id,\n      ''attack_outcome'',''hit'',''attack_result'',v_attack,\n      ''damage_held'',v_damage,''target_actor_id'',v_target.actor_id,\n      ''target_name'',v_target.display_name,\n      ''missile_name'',coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n        ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n    UPDATE gm_s02.receipts\n       SET v5_combat_applied_at=clock_timestamp(),\n           v5_combat_operation_id=p_operation_id,\n           v5_combat_apply_result=v_deflect_pending\n     WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;\n    RETURN v_deflect_pending;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_attack$;

CREATE OR REPLACE FUNCTION public.s02_get_pending_deflect_missiles_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_targets jsonb:='[]'::jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status IN ('pending','deflected','caught')
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',actor_id,'name',display_name,'actor_type',actor_type,
      'armor_class',armor_class
    ) ORDER BY display_name),'[]'::jsonb)
    INTO v_targets
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id<>v_member::text AND hit_points>0;
  RETURN jsonb_build_object(
    'status',v_window.status,'window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),
      CASE WHEN v_window.attacker_actor_id LIKE 'gm:%' THEN 'Oyun Yöneticisi'
           ELSE 'Saldıran yaratık' END),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'weapon_name',v_window.weapon_name,'missile_name',v_window.missile_name,
    'catchable',v_window.catchable AND v_window.free_hand_available,
    'free_hand_available',v_window.free_hand_available,
    'reduction_roll',v_window.reduction_roll,'reduction_total',v_window.reduction_total,
    'damage_after_reduction',v_window.damage_after_reduction,
    'caught',v_window.caught,'result',v_window.result,
    'throw_targets',v_targets
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) TO authenticated;


CREATE OR REPLACE FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_attacker_size integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_attacker_token_count integer;
  v_hostile record;
  v_hostile_size integer;
  v_gap_x integer;
  v_gap_y integer;
BEGIN
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;
  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  IF NOT FOUND OR v_attacker.hit_points<=0 OR v_attacker.actor_type<>'player' THEN
    RETURN false;
  END IF;
  SELECT count(*),min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_attacker_token_count,v_attacker_x,v_attacker_y,v_attacker_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_attacker_actor_id;
  IF v_attacker_token_count<>1 OR v_attacker_x IS NULL OR v_attacker_y IS NULL
     OR lower(coalesce(v_attacker_token->>'kind',''))<>'pc' THEN
    RETURN false;
  END IF;
  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_attacker.sheet_snapshot);
  IF v_attacker_size IS NULL THEN RETURN false; END IF;

  FOR v_hostile IN
    SELECT c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot,
           count(*) token_count,
           min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END) token_x,
           min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END) token_y,
           min(lower(coalesce(e.value->>'kind',''))) token_kind
      FROM gm_combat.combatant_states c
      JOIN LATERAL jsonb_array_elements(v_scene.scene_json->'entities') e(value)
        ON e.value->>'actorId'=c.actor_id
     WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
       AND c.actor_id<>p_attacker_actor_id AND c.hit_points>0
       AND lower(coalesce(e.value->>'kind','')) IN ('enemy','ally','pc')
       AND c.actor_type IN ('player','npc')
     GROUP BY c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot
  LOOP
    IF v_hostile.token_count<>1 OR v_hostile.token_x IS NULL OR v_hostile.token_y IS NULL
       OR (v_hostile.actor_type='player' AND v_hostile.token_kind<>'pc')
       OR (v_hostile.actor_type='npc' AND v_hostile.token_kind='pc')
       OR v_hostile.token_kind<>'enemy' THEN
      CONTINUE;
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_hostile.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) THEN
      CONTINUE;
    END IF;
    v_hostile_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_hostile.actor_type,v_hostile.sheet_snapshot
    );
    IF v_hostile_size IS NULL THEN CONTINUE; END IF;
    v_gap_x:=greatest(0,v_attacker_x-(v_hostile.token_x+v_hostile_size-1),
      v_hostile.token_x-(v_attacker_x+v_attacker_size-1));
    v_gap_y:=greatest(0,v_attacker_y-(v_hostile.token_y+v_hostile_size-1),
      v_hostile.token_y-(v_attacker_y+v_attacker_size-1));
    IF greatest(v_gap_x,v_gap_y)*5<=5
       AND gm_scene.combatant_can_see_actor_2014(
         p_room_id,p_encounter_id,v_hostile.actor_id,p_attacker_actor_id
       ) THEN
      RETURN true;
    END IF;
  END LOOP;
  RETURN false;
END;
$fn$;
ALTER FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_resolve_deflect_missiles_2014(
  p_code text,
  p_invite text,
  p_window_id uuid,
  p_decision text,
  p_throw_target_actor_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_monk gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_character jsonb;
  v_new_ki_state jsonb;
  v_ki_remaining integer;
  v_level integer;
  v_dex integer;
  v_dex_mod integer;
  v_prof integer;
  v_reduction_roll integer;
  v_reduction integer;
  v_damage_after integer;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_status text;
  v_old_role text;
  v_old_deflect_window_id text;
  v_command_id uuid;
  v_operation_id uuid;
  v_request_id uuid;
  v_key text;
  v_digest text;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_count integer;
  v_to_count integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_from_size integer;
  v_to_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_cover jsonb;
  v_target_ac integer;
  v_disadvantage boolean:=false;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_dice_sides integer;
  v_dice_count integer;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_sum integer:=0;
  v_attack_bonus integer;
  v_attack_total integer;
  v_hit boolean:=false;
  v_critical boolean:=false;
  v_i integer;
  v_damage integer:=0;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('deflect','pass','catch','drop','throw') THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','DEFLECT_MISSILES_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_monk FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_monk.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_MONK_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_monk.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[3-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_PLAYER_BINDING_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 3 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_LEVEL_INVALID');
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_monk.conditions,'[]'::jsonb)) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
      IN ('incapacitated','unconscious','paralyzed','petrified','stunned')) THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_INCAPACITATED');
  END IF;

  IF p_decision IN ('deflect','pass') THEN
    IF v_window.status<>'pending' THEN
      IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
        RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
      END IF;
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_WINDOW_ALREADY_RESOLVED');
    END IF;
    IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_REVISION_CHANGED');
    END IF;
    IF p_decision='deflect' THEN
      SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text FOR UPDATE;
      IF NOT FOUND OR NOT v_reaction.reaction_available THEN
        RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_REACTION_UNAVAILABLE');
      END IF;
      v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
        nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
      v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
      v_reduction_roll:=1+floor(random()*10)::integer;
      v_reduction:=greatest(0,v_reduction_roll+v_dex_mod+v_level);
      v_damage_after:=greatest(0,v_window.incoming_damage-v_reduction);
    ELSE
      v_reduction_roll:=0;v_reduction:=0;v_damage_after:=v_window.incoming_damage;
    END IF;

    IF v_window.source_kind='s02_attack' THEN
      v_effect:=jsonb_build_object(
        'type','damage','target_actor_id',v_window.target_actor_id,
        'source_actor_id',v_window.attacker_actor_id,
        'amount',v_damage_after,'damage_type',v_window.damage_type,
        'magical',v_window.magical
      );
    ELSE
      v_effect:=(coalesce(v_window.source_effect,'{}'::jsonb) - 'missile_context')
        ||jsonb_build_object(
          'amount',v_damage_after,
          'magical',coalesce((v_window.source_effect #>> '{missile_context,magical}')::boolean,false)
        );
    END IF;
    v_effects:=jsonb_build_array(v_effect);
    v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
    v_key:='deflect-missiles:'||p_window_id::text||':damage';
    v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
    v_old_role:=current_setting('request.jwt.claim.role',true);
    PERFORM set_config('request.jwt.claim.role','service_role',true);
    v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
    PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
    v_result:=public.gm_v5_apply_combat_effects_v1(
      v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
      v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
      v_key,v_digest,v_effects
    );
    PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
    PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
    IF v_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_result;
    END IF;
    IF p_decision='deflect' THEN
      UPDATE gm_combat.combatant_reaction_states
         SET reaction_available=false,last_spent_at=clock_timestamp(),
             revision=revision+1,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text AND reaction_available=true;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_REACTION_ATOMIC_SPEND_FAILED'; END IF;
    END IF;

    v_status:=CASE WHEN p_decision='pass' THEN 'passed'
      WHEN v_damage_after=0 AND v_window.catchable AND v_window.free_hand_available THEN 'deflected'
      ELSE 'resolved' END;
    v_result:=jsonb_build_object(
      'decision',p_decision,'reduction_roll',v_reduction_roll,
      'reduction_total',v_reduction,'incoming_damage',v_window.incoming_damage,
      'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
      'reaction_spent',p_decision='deflect',
      'catch_available',v_status='deflected',
      'missile_name',v_window.missile_name,
      'combat_result',v_result,
      'resulting_revision',v_result->'resulting_revision'
    );
    IF v_window.source_kind='s02_attack' THEN
      UPDATE gm_s02.receipts
         SET v5_combat_apply_result=jsonb_build_object(
           'contract_version','GM_OWNER_RESULT_V1','status','committed',
           'receipt_id',v_window.attack_receipt_id,
           'original_operation_id',v5_combat_operation_id,
           'attack_outcome','hit','attack_result',result,
           'combat_result',v_result->'combat_result',
           'deflect_missiles',v_result,
           'resulting_revision',v_result->'resulting_revision',
           'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
             'action','query_operation','retry_after_ms',0)
         )
       WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
         AND v5_combat_operation_id IS NOT NULL;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status=v_status,last_decision=p_decision,
           reduction_roll=v_reduction_roll,reduction_total=v_reduction,
           damage_after_reduction=v_damage_after,result=v_result,
           expected_revision=coalesce((v_result->>'resulting_revision')::bigint,v_encounter.revision),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
  END IF;

  IF p_decision IN ('catch','drop') THEN
    IF v_window.status<>'deflected' OR v_window.damage_after_reduction<>0
       OR NOT v_window.catchable OR NOT v_window.free_hand_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_CATCH_NOT_AVAILABLE');
    END IF;
    IF p_decision='catch' THEN
      UPDATE gm_combat.deflect_missile_windows_2014
         SET status='caught',caught=true,last_decision='catch',
             result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',true),
             updated_at=clock_timestamp()
       WHERE window_id=p_window_id;
      RETURN jsonb_build_object('status','caught','window_id',p_window_id,
        'missile_name',v_window.missile_name);
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status='resolved',last_decision='drop',
           result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',false),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status','resolved','window_id',p_window_id,'caught',false);
  END IF;

  -- The caught missile may be thrown as part of the same reaction. Range,
  -- target AC, cover, DEX/proficiency, attack roll, Ki and damage are server-owned.
  IF v_window.status<>'caught' OR NOT v_window.caught
     OR nullif(btrim(coalesce(p_throw_target_actor_id,'')),'') IS NULL
     OR p_throw_target_actor_id=v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_NOT_AVAILABLE');
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=p_throw_target_actor_id FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TARGET_INVALID');
  END IF;
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_window.encounter_id::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_GRID_REQUIRED');
  END IF;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_from_count,v_from_x,v_from_y,v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_to_count,v_to_x,v_to_y,v_to_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_throw_target_actor_id;
  IF coalesce(v_from_count,0)<>1 OR coalesce(v_to_count,0)<>1
     OR v_from_x IS NULL OR v_from_y IS NULL OR v_to_x IS NULL OR v_to_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_NOT_MAPPED');
  END IF;
  IF (v_monk.actor_type='player' AND lower(coalesce(v_from_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='player' AND lower(coalesce(v_to_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='npc' AND lower(coalesce(v_to_token->>'kind',''))='pc') THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_KIND_INVALID');
  END IF;
  v_from_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_monk.sheet_snapshot);
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_ACTOR_SIZE_UNKNOWN');
  END IF;
  v_gap_x:=greatest(0,v_from_x-(v_to_x+v_to_size-1),v_to_x-(v_from_x+v_from_size-1));
  v_gap_y:=greatest(0,v_from_y-(v_to_y+v_to_size-1),v_to_y-(v_from_y+v_from_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_OUT_OF_RANGE',
      'distance_ft',v_distance_ft,'normal_range_ft',20,'long_range_ft',60);
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room.id,v_window.encounter_id,v_member::text,p_throw_target_actor_id
  );
  IF v_cover->>'cover_level'='total' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOTAL_COVER');
  END IF;
  v_disadvantage:=v_distance_ft>20 OR gm_scene.dodge_attack_disadvantage_2014(
    v_room.id,v_window.encounter_id,p_throw_target_actor_id,v_member::text
  ) OR gm_scene.ranged_attack_close_hostile_disadvantage_2014(
    v_room.id,v_window.encounter_id,v_member::text
  );
  v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
    nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
  v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
  v_prof:=2+floor((v_level-1)::numeric/4)::integer;
  v_attack_bonus:=v_dex_mod+v_prof;
  v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_disadvantage THEN 1+floor(random()*20)::integer ELSE NULL END;
  v_natural:=CASE WHEN v_natural_b IS NULL THEN v_natural_a ELSE least(v_natural_a,v_natural_b) END;
  v_attack_total:=v_natural+v_dex_mod+v_prof;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice_sides:=CASE WHEN v_level>=17 THEN 10 WHEN v_level>=11 THEN 8
    WHEN v_level>=5 THEN 6 ELSE 4 END;
  v_dice_count:=CASE WHEN v_critical THEN 2 ELSE 1 END;
  IF v_hit THEN
    FOR v_i IN 1..v_dice_count LOOP
      v_reduction_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_reduction_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_reduction_roll);
    END LOOP;
    v_damage:=greatest(0,v_damage_sum+v_dex_mod);
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_NO_KI');
  END IF;
  v_ki_remaining:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_CHARACTER_MISSING'; END IF;
  v_new_ki_state:=jsonb_build_object('max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_SYNC_FAILED'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
      coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_APPROVED_SHEET_SYNC_FAILED'; END IF;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
      coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
      jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
        'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','damage','target_actor_id',p_throw_target_actor_id,
    'source_actor_id',v_member::text,'amount',v_damage,
    'damage_type',v_window.damage_type,'magical',v_window.magical
  ));
  v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
  v_key:='deflect-missiles:'||p_window_id::text||':throw';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||p_throw_target_actor_id,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
  PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBAT_APPLY_FAILED: %',v_result->>'error_code';
  END IF;
  v_result:=jsonb_build_object(
    'missile_name',v_window.missile_name,'target_actor_id',p_throw_target_actor_id,
    'attack_d20',CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END,
    'attack_total',v_attack_total,'attack_bonus',v_dex_mod+v_prof,
    'target_ac',v_target_ac,'distance_ft',v_distance_ft,
    'normal_range_ft',20,'long_range_ft',60,
    'disadvantage',v_disadvantage,'critical',v_critical,'hit',v_hit,
    'damage_dice_sides',v_dice_sides,'damage_dice',v_damage_dice,
    'damage',v_damage,'damage_type',v_window.damage_type,
    'ki_spent',1,'ki_remaining',v_ki_remaining,
    'combat_result',v_result
  );
  UPDATE gm_combat.deflect_missile_windows_2014
     SET status='thrown',last_decision='throw',result=coalesce(result,'{}'::jsonb)||jsonb_build_object('throw_result',v_result),
         updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status','thrown','window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) TO authenticated;

DO $patch_deflect_idempotency$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)'::regprocedure
  );
  v_old:=E'  IF p_decision IN (''deflect'',''pass'') THEN';
  v_new:=E'  IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL AND (\n'
    ||E'       (p_decision=''deflect'' AND v_window.status IN (''deflected'',''resolved''))\n'
    ||E'       OR (p_decision=''pass'' AND v_window.status=''passed'')\n'
    ||E'       OR (p_decision=''catch'' AND v_window.status=''caught'')\n'
    ||E'       OR (p_decision=''drop'' AND v_window.status=''resolved'')\n'
    ||E'       OR (p_decision=''throw'' AND v_window.status=''thrown'')) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''duplicate'',''window_id'',p_window_id,\n'
    ||E'      ''stage'',v_window.status,''result'',v_window.result);\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_IDEMPOTENCY_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_deflect_idempotency$;

NOTIFY pgrst,'reload schema';
COMMIT;

  ),
  catchable boolean NOT NULL DEFAULT false,
  free_hand_available boolean NOT NULL DEFAULT false,
  expected_revision bigint NOT NULL CHECK (expected_revision >= 1),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','deflected','caught','passed','resolved','thrown')),
  reduction_roll integer CHECK (reduction_roll BETWEEN 0 AND 10),
  reduction_total integer CHECK (reduction_total >= 0),
  damage_after_reduction integer CHECK (damage_after_reduction BETWEEN 0 AND 99999),
  caught boolean NOT NULL DEFAULT false,
  last_decision text,
  result jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT deflect_missile_encounter_fk
    FOREIGN KEY (encounter_id)
    REFERENCES gm_combat.encounters(encounter_id) ON DELETE CASCADE
);

CREATE UNIQUE INDEX deflect_missile_receipt_unique_2014
  ON gm_combat.deflect_missile_windows_2014(attack_receipt_id)
  WHERE attack_receipt_id IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_effect_key_unique_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,source_idempotency_key)
  WHERE source_idempotency_key IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_one_open_window_2014
  ON gm_combat.deflect_missile_windows_2014(encounter_id)
  WHERE status IN ('pending','deflected','caught');
CREATE INDEX deflect_missile_target_pending_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,target_actor_id,status,created_at DESC);

ALTER TABLE gm_combat.deflect_missile_windows_2014 OWNER TO postgres;
ALTER TABLE gm_combat.deflect_missile_windows_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.deflect_missile_windows_2014 FROM PUBLIC,anon,authenticated,service_role;
COMMENT ON TABLE gm_combat.deflect_missile_windows_2014 IS
  'Server-owned D&D 5e 2014 Deflect Missiles reaction window. Damage is held until the target Monk resolves the reaction.';

-- Extend the generic V5 damage-owner path for explicitly identified GM/NPC ranged-weapon hits.
-- Existing untagged damage remains unchanged; generic damage is never guessed to be an attack.
DO $patch_combat_effects$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
  );

  v_old:='  v_now timestamptz := clock_timestamp();';
  v_new:=v_old||E'\n  v_deflect_effect jsonb;\n  v_deflect_target gm_combat.combatant_states%ROWTYPE;\n  v_deflect_reaction gm_combat.combatant_reaction_states%ROWTYPE;\n  v_deflect_window gm_combat.deflect_missile_windows_2014%ROWTYPE;\n  v_deflect_level integer;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_window_id uuid;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT EXISTS (SELECT 1 FROM gm_combat.combatant_states WHERE encounter_id=p_encounter_id) THEN\n    RAISE EXCEPTION ''V5_COMBATANT_STATE_NOT_SEEDED'';\n  END IF;';
  v_new:=E'  SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n   WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n     AND status IN (''pending'',''deflected'',''caught'') FOR UPDATE;\n  IF FOUND AND current_setting(''gm_combat.deflect_window_id'',true) IS DISTINCT FROM v_deflect_window.window_id::text\n     AND v_deflect_window.source_idempotency_key IS DISTINCT FROM p_idempotency_key THEN\n    RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n      ''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'',''window_id'',v_deflect_window.window_id);\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PENDING_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- GM ranged-reaction source-key replay must happen before the encounter
  -- revision guard because resolving the defender's reaction advances it.
  v_old:=E'  SELECT * INTO v_encounter FROM gm_combat.encounters\n   WHERE encounter_id=p_encounter_id AND room_id=p_room_id\n   FOR UPDATE;';
  v_new:=E'  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n'
    ||E'    SELECT value INTO v_deflect_effect FROM jsonb_array_elements(p_effects)\n'
    ||E'     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon'' LIMIT 1;\n'
    ||E'    IF v_deflect_effect IS NOT NULL THEN\n'
    ||E'      SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n'
    ||E'       WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n'
    ||E'      IF FOUND THEN\n'
    ||E'        IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n'
    ||E'           OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n'
    ||E'            ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n'
    ||E'        END IF;\n'
    ||E'        IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n'
    ||E'            ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'            ''target_actor_id'',v_deflect_window.target_actor_id,\n'
    ||E'            ''damage_held'',v_deflect_window.incoming_damage,''stage'',v_deflect_window.status);\n'
    ||E'        END IF;\n'
    ||E'        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n'
    ||E'          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'          ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n'
    ||E'      END IF;\n'
    ||E'    END IF;\n'
    ||E'  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_GM_REPLAY_EARLY_LOOKUP_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  FOR v_effect IN SELECT value FROM jsonb_array_elements(p_effects)\n  LOOP';
  v_new:=E'  -- A GM/NPC ranged-weapon hit must be tagged explicitly by the attack resolver.\n  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n    SELECT value INTO v_deflect_effect\n      FROM jsonb_array_elements(p_effects)\n     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon''\n     LIMIT 1;\n  END IF;\n  IF v_deflect_effect IS NOT NULL THEN\n    SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n     WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n    IF FOUND THEN\n      IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n         OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n          ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n      END IF;\n      IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n          ''target_actor_id'',v_deflect_window.target_actor_id,\n          ''damage_held'',v_deflect_window.incoming_damage,\n          ''stage'',v_deflect_window.status);\n      END IF;\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n        ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n        ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n    END IF;\n    IF jsonb_array_length(p_effects)<>1\n       OR coalesce(v_deflect_effect #>> ''{missile_context,missile_name}'','''')='''' THEN\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n        ''error_code'',''DEFLECT_MISSILES_ATTACK_CONTEXT_INVALID'');\n    END IF;\n    SELECT * INTO v_deflect_target FROM gm_combat.combatant_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_deflect_effect->>''target_actor_id'' FOR UPDATE;\n    IF FOUND AND v_deflect_target.actor_type=''player''\n       AND translate(lower(coalesce(v_deflect_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n       AND coalesce(v_deflect_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n       AND (v_deflect_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n       AND v_deflect_target.hit_points>0\n       AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_deflect_target.conditions,''[]''::jsonb)) c(value)\n         WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n           IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n      SELECT * INTO v_deflect_reaction FROM gm_combat.combatant_reaction_states\n       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n         AND actor_id=v_deflect_target.actor_id FOR UPDATE;\n      IF FOUND AND v_deflect_reaction.reaction_available THEN\n        v_deflect_catchable:=coalesce((v_deflect_effect #>> ''{missile_context,missile_catchable}'')::boolean,false);\n        IF jsonb_typeof(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n          SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n            INTO v_deflect_hands_used,v_deflect_two_handed\n            FROM jsonb_array_elements(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n        END IF;\n        v_deflect_window_id:=gen_random_uuid();\n        INSERT INTO gm_combat.deflect_missile_windows_2014(\n          window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n          source_idempotency_key,source_effect,incoming_damage,damage_type,magical,\n          weapon_name,missile_name,catchable,free_hand_available,expected_revision\n        ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_deflect_target.actor_id,\n          coalesce(v_deflect_effect->>''source_actor_id'',''gm:''||p_gm_user_id::text),''gm_effect'',\n          p_idempotency_key,v_deflect_effect,(v_deflect_effect->>''amount'')::integer,\n          lower(v_deflect_effect->>''damage_type''),coalesce((v_deflect_effect #>> ''{missile_context,magical}'')::boolean,false),\n          nullif(v_deflect_effect #>> ''{missile_context,weapon_name}'',''''),v_deflect_effect #>> ''{missile_context,missile_name}'',\n          v_deflect_catchable,(v_deflect_hands_used<2 AND NOT v_deflect_two_handed),p_expected_revision);\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window_id,\n          ''target_actor_id'',v_deflect_target.actor_id,\n          ''damage_held'',(v_deflect_effect->>''amount'')::integer,\n          ''missile_name'',v_deflect_effect #>> ''{missile_context,missile_name}'',\n          ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n            ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n      END IF;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PREFLIGHT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_combat_effects$;

-- Extend and patch the player S-02 weapon receipt owner without replacing newer
-- Extra Attack, Flurry, Sneak Attack, ammunition, and resource synchronization logic.
DO $patch_s02_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );

  v_old:='  v_new_ki_state jsonb;';
  v_new:=v_old||E'\n  v_deflect_triggered boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_free_hand boolean:=false;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_reaction_available boolean:=false;\n  v_deflect_monk_level integer:=0;\n  v_deflect_window_id uuid;\n  v_deflect_revision bigint;\n  v_deflect_pending jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT FOUND OR v_encounter.status<>''active''\n     OR v_encounter.created_by IS NULL THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_S02_ATTACK_ENCOUNTER_NOT_ACTIVE'');\n  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (SELECT 1 FROM gm_combat.deflect_missile_windows_2014 w\n      WHERE w.room_id=p_room_id AND w.encounter_id=p_encounter_id\n        AND w.status IN (''pending'',''deflected'',''caught'')\n        AND w.attack_receipt_id IS DISTINCT FROM p_receipt_id) THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'');\n  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF coalesce((v_attack->>''sneak_attack_applied'')::boolean,false) THEN';
  v_new:=E'  -- S-02 receipts contain only weapon attacks. A positive normal range therefore\n  -- identifies a ranged weapon attack (including a thrown weapon), not a spell attack.\n  IF v_hit AND NOT v_monk_flurry\n     AND coalesce(v_attack->>''range_normal_ft'','''') ~ ''^[1-9][0-9]*$''\n     AND v_target.actor_type=''player''\n     AND translate(lower(coalesce(v_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n     AND coalesce(v_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n     AND (v_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n     AND v_target.hit_points>0\n     AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n       WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n         IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n    SELECT reaction_available INTO v_deflect_reaction_available\n      FROM gm_combat.combatant_reaction_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_target.actor_id FOR UPDATE;\n    IF coalesce(v_deflect_reaction_available,false) THEN\n      v_deflect_monk_level:=(v_target.sheet_snapshot->>''level'')::integer;\n      v_deflect_catchable:=\n        (coalesce((v_attack->>''ammunition_required'')::boolean,false)\n          AND nullif(v_attack->>''ammunition_name'','''') IS NOT NULL)\n        OR coalesce((v_attack->>''thrown_attack'')::boolean,false)\n        OR lower(coalesce(v_attack->>''weapon_name'','''')) IN\n          (''dagger'',''hançer'',''handaxe'',''el baltası'',''light hammer'',''hafif çekiç'',\n           ''dart'',''ok'',''arrow'',''javelin'',''mızrak'',''spear'',''trident'',''üç dişli mızrak'',''net'',''ağ'');\n      IF jsonb_typeof(v_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n        SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n          INTO v_deflect_hands_used,v_deflect_two_handed\n          FROM jsonb_array_elements(v_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n      END IF;\n      v_deflect_free_hand:=(v_deflect_hands_used<2 AND NOT v_deflect_two_handed);\n      v_deflect_triggered:=true;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_TRIGGER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,';
  v_new:='    ''amount'',CASE WHEN v_hit AND NOT v_deflect_triggered THEN v_damage ELSE 0 END,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_HOLD_DAMAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  UPDATE gm_s02.receipts\n     SET v5_combat_applied_at=clock_timestamp(),\n         v5_combat_operation_id=p_operation_id,\n         v5_combat_apply_result=v_result\n   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;';
  v_new:=E'  IF v_deflect_triggered THEN\n    SELECT revision INTO v_deflect_revision FROM gm_combat.encounters\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;\n    v_deflect_window_id:=gen_random_uuid();\n    INSERT INTO gm_combat.deflect_missile_windows_2014(\n      window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n      attack_receipt_id,incoming_damage,damage_type,magical,weapon_name,missile_name,\n      catchable,free_hand_available,expected_revision\n    ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_target.actor_id,p_member_id::text,\n      ''s02_attack'',p_receipt_id,v_damage,v_damage_type,v_magical,\n      coalesce(v_attack->>''weapon_name'',''Menzilli silah''),\n      coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      v_deflect_catchable,v_deflect_free_hand,v_deflect_revision);\n    v_deflect_pending:=jsonb_build_object(\n      ''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n      ''receipt_id'',p_receipt_id,''window_id'',v_deflect_window_id,\n      ''attack_outcome'',''hit'',''attack_result'',v_attack,\n      ''damage_held'',v_damage,''target_actor_id'',v_target.actor_id,\n      ''target_name'',v_target.display_name,\n      ''missile_name'',coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n        ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n    UPDATE gm_s02.receipts\n       SET v5_combat_applied_at=clock_timestamp(),\n           v5_combat_operation_id=p_operation_id,\n           v5_combat_apply_result=v_deflect_pending\n     WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;\n    RETURN v_deflect_pending;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_attack$;

CREATE OR REPLACE FUNCTION public.s02_get_pending_deflect_missiles_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_targets jsonb:='[]'::jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status IN ('pending','deflected','caught')
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',actor_id,'name',display_name,'actor_type',actor_type,
      'armor_class',armor_class
    ) ORDER BY display_name),'[]'::jsonb)
    INTO v_targets
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id<>v_member::text AND hit_points>0;
  RETURN jsonb_build_object(
    'status',v_window.status,'window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),
      CASE WHEN v_window.attacker_actor_id LIKE 'gm:%' THEN 'Oyun Yöneticisi'
           ELSE 'Saldıran yaratık' END),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'weapon_name',v_window.weapon_name,'missile_name',v_window.missile_name,
    'catchable',v_window.catchable AND v_window.free_hand_available,
    'free_hand_available',v_window.free_hand_available,
    'reduction_roll',v_window.reduction_roll,'reduction_total',v_window.reduction_total,
    'damage_after_reduction',v_window.damage_after_reduction,
    'caught',v_window.caught,'result',v_window.result,
    'throw_targets',v_targets
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) TO authenticated;


CREATE OR REPLACE FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_attacker_size integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_attacker_token_count integer;
  v_hostile record;
  v_hostile_size integer;
  v_gap_x integer;
  v_gap_y integer;
BEGIN
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;
  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  IF NOT FOUND OR v_attacker.hit_points<=0 OR v_attacker.actor_type<>'player' THEN
    RETURN false;
  END IF;
  SELECT count(*),min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_attacker_token_count,v_attacker_x,v_attacker_y,v_attacker_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_attacker_actor_id;
  IF v_attacker_token_count<>1 OR v_attacker_x IS NULL OR v_attacker_y IS NULL
     OR lower(coalesce(v_attacker_token->>'kind',''))<>'pc' THEN
    RETURN false;
  END IF;
  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_attacker.sheet_snapshot);
  IF v_attacker_size IS NULL THEN RETURN false; END IF;

  FOR v_hostile IN
    SELECT c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot,
           count(*) token_count,
           min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END) token_x,
           min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END) token_y,
           min(lower(coalesce(e.value->>'kind',''))) token_kind
      FROM gm_combat.combatant_states c
      JOIN LATERAL jsonb_array_elements(v_scene.scene_json->'entities') e(value)
        ON e.value->>'actorId'=c.actor_id
     WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
       AND c.actor_id<>p_attacker_actor_id AND c.hit_points>0
       AND lower(coalesce(e.value->>'kind','')) IN ('enemy','ally','pc')
       AND c.actor_type IN ('player','npc')
     GROUP BY c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot
  LOOP
    IF v_hostile.token_count<>1 OR v_hostile.token_x IS NULL OR v_hostile.token_y IS NULL
       OR (v_hostile.actor_type='player' AND v_hostile.token_kind<>'pc')
       OR (v_hostile.actor_type='npc' AND v_hostile.token_kind='pc')
       OR v_hostile.token_kind<>'enemy' THEN
      CONTINUE;
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_hostile.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) THEN
      CONTINUE;
    END IF;
    v_hostile_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_hostile.actor_type,v_hostile.sheet_snapshot
    );
    IF v_hostile_size IS NULL THEN CONTINUE; END IF;
    v_gap_x:=greatest(0,v_attacker_x-(v_hostile.token_x+v_hostile_size-1),
      v_hostile.token_x-(v_attacker_x+v_attacker_size-1));
    v_gap_y:=greatest(0,v_attacker_y-(v_hostile.token_y+v_hostile_size-1),
      v_hostile.token_y-(v_attacker_y+v_attacker_size-1));
    IF greatest(v_gap_x,v_gap_y)*5<=5
       AND gm_scene.combatant_can_see_actor_2014(
         p_room_id,p_encounter_id,v_hostile.actor_id,p_attacker_actor_id
       ) THEN
      RETURN true;
    END IF;
  END LOOP;
  RETURN false;
END;
$fn$;
ALTER FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_resolve_deflect_missiles_2014(
  p_code text,
  p_invite text,
  p_window_id uuid,
  p_decision text,
  p_throw_target_actor_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_monk gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_character jsonb;
  v_new_ki_state jsonb;
  v_ki_remaining integer;
  v_level integer;
  v_dex integer;
  v_dex_mod integer;
  v_prof integer;
  v_reduction_roll integer;
  v_reduction integer;
  v_damage_after integer;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_status text;
  v_old_role text;
  v_old_deflect_window_id text;
  v_command_id uuid;
  v_operation_id uuid;
  v_request_id uuid;
  v_key text;
  v_digest text;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_count integer;
  v_to_count integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_from_size integer;
  v_to_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_cover jsonb;
  v_target_ac integer;
  v_disadvantage boolean:=false;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_dice_sides integer;
  v_dice_count integer;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_sum integer:=0;
  v_attack_bonus integer;
  v_attack_total integer;
  v_hit boolean:=false;
  v_critical boolean:=false;
  v_i integer;
  v_damage integer:=0;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('deflect','pass','catch','drop','throw') THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','DEFLECT_MISSILES_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_monk FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_monk.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_MONK_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_monk.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[3-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_PLAYER_BINDING_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 3 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_LEVEL_INVALID');
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_monk.conditions,'[]'::jsonb)) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
      IN ('incapacitated','unconscious','paralyzed','petrified','stunned')) THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_INCAPACITATED');
  END IF;

  IF p_decision IN ('deflect','pass') THEN
    IF v_window.status<>'pending' THEN
      IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
        RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
      END IF;
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_WINDOW_ALREADY_RESOLVED');
    END IF;
    IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_REVISION_CHANGED');
    END IF;
    IF p_decision='deflect' THEN
      SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text FOR UPDATE;
      IF NOT FOUND OR NOT v_reaction.reaction_available THEN
        RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_REACTION_UNAVAILABLE');
      END IF;
      v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
        nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
      v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
      v_reduction_roll:=1+floor(random()*10)::integer;
      v_reduction:=greatest(0,v_reduction_roll+v_dex_mod+v_level);
      v_damage_after:=greatest(0,v_window.incoming_damage-v_reduction);
    ELSE
      v_reduction_roll:=0;v_reduction:=0;v_damage_after:=v_window.incoming_damage;
    END IF;

    IF v_window.source_kind='s02_attack' THEN
      v_effect:=jsonb_build_object(
        'type','damage','target_actor_id',v_window.target_actor_id,
        'source_actor_id',v_window.attacker_actor_id,
        'amount',v_damage_after,'damage_type',v_window.damage_type,
        'magical',v_window.magical
      );
    ELSE
      v_effect:=(coalesce(v_window.source_effect,'{}'::jsonb) - 'missile_context')
        ||jsonb_build_object(
          'amount',v_damage_after,
          'magical',coalesce((v_window.source_effect #>> '{missile_context,magical}')::boolean,false)
        );
    END IF;
    v_effects:=jsonb_build_array(v_effect);
    v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
    v_key:='deflect-missiles:'||p_window_id::text||':damage';
    v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
    v_old_role:=current_setting('request.jwt.claim.role',true);
    PERFORM set_config('request.jwt.claim.role','service_role',true);
    v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
    PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
    v_result:=public.gm_v5_apply_combat_effects_v1(
      v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
      v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
      v_key,v_digest,v_effects
    );
    PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
    PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
    IF v_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_result;
    END IF;
    IF p_decision='deflect' THEN
      UPDATE gm_combat.combatant_reaction_states
         SET reaction_available=false,last_spent_at=clock_timestamp(),
             revision=revision+1,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text AND reaction_available=true;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_REACTION_ATOMIC_SPEND_FAILED'; END IF;
    END IF;

    v_status:=CASE WHEN p_decision='pass' THEN 'passed'
      WHEN v_damage_after=0 AND v_window.catchable AND v_window.free_hand_available THEN 'deflected'
      ELSE 'resolved' END;
    v_result:=jsonb_build_object(
      'decision',p_decision,'reduction_roll',v_reduction_roll,
      'reduction_total',v_reduction,'incoming_damage',v_window.incoming_damage,
      'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
      'reaction_spent',p_decision='deflect',
      'catch_available',v_status='deflected',
      'missile_name',v_window.missile_name,
      'combat_result',v_result,
      'resulting_revision',v_result->'resulting_revision'
    );
    IF v_window.source_kind='s02_attack' THEN
      UPDATE gm_s02.receipts
         SET v5_combat_apply_result=jsonb_build_object(
           'contract_version','GM_OWNER_RESULT_V1','status','committed',
           'receipt_id',v_window.attack_receipt_id,
           'original_operation_id',v5_combat_operation_id,
           'attack_outcome','hit','attack_result',result,
           'combat_result',v_result->'combat_result',
           'deflect_missiles',v_result,
           'resulting_revision',v_result->'resulting_revision',
           'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
             'action','query_operation','retry_after_ms',0)
         )
       WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
         AND v5_combat_operation_id IS NOT NULL;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status=v_status,last_decision=p_decision,
           reduction_roll=v_reduction_roll,reduction_total=v_reduction,
           damage_after_reduction=v_damage_after,result=v_result,
           expected_revision=coalesce((v_result->>'resulting_revision')::bigint,v_encounter.revision),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
  END IF;

  IF p_decision IN ('catch','drop') THEN
    IF v_window.status<>'deflected' OR v_window.damage_after_reduction<>0
       OR NOT v_window.catchable OR NOT v_window.free_hand_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_CATCH_NOT_AVAILABLE');
    END IF;
    IF p_decision='catch' THEN
      UPDATE gm_combat.deflect_missile_windows_2014
         SET status='caught',caught=true,last_decision='catch',
             result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',true),
             updated_at=clock_timestamp()
       WHERE window_id=p_window_id;
      RETURN jsonb_build_object('status','caught','window_id',p_window_id,
        'missile_name',v_window.missile_name);
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status='resolved',last_decision='drop',
           result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',false),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status','resolved','window_id',p_window_id,'caught',false);
  END IF;

  -- The caught missile may be thrown as part of the same reaction. Range,
  -- target AC, cover, DEX/proficiency, attack roll, Ki and damage are server-owned.
  IF v_window.status<>'caught' OR NOT v_window.caught
     OR nullif(btrim(coalesce(p_throw_target_actor_id,'')),'') IS NULL
     OR p_throw_target_actor_id=v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_NOT_AVAILABLE');
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=p_throw_target_actor_id FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TARGET_INVALID');
  END IF;
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_window.encounter_id::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_GRID_REQUIRED');
  END IF;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_from_count,v_from_x,v_from_y,v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_to_count,v_to_x,v_to_y,v_to_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_throw_target_actor_id;
  IF coalesce(v_from_count,0)<>1 OR coalesce(v_to_count,0)<>1
     OR v_from_x IS NULL OR v_from_y IS NULL OR v_to_x IS NULL OR v_to_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_NOT_MAPPED');
  END IF;
  IF (v_monk.actor_type='player' AND lower(coalesce(v_from_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='player' AND lower(coalesce(v_to_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='npc' AND lower(coalesce(v_to_token->>'kind',''))='pc') THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_KIND_INVALID');
  END IF;
  v_from_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_monk.sheet_snapshot);
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_ACTOR_SIZE_UNKNOWN');
  END IF;
  v_gap_x:=greatest(0,v_from_x-(v_to_x+v_to_size-1),v_to_x-(v_from_x+v_from_size-1));
  v_gap_y:=greatest(0,v_from_y-(v_to_y+v_to_size-1),v_to_y-(v_from_y+v_from_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_OUT_OF_RANGE',
      'distance_ft',v_distance_ft,'normal_range_ft',20,'long_range_ft',60);
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room.id,v_window.encounter_id,v_member::text,p_throw_target_actor_id
  );
  IF v_cover->>'cover_level'='total' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOTAL_COVER');
  END IF;
  v_disadvantage:=v_distance_ft>20 OR gm_scene.dodge_attack_disadvantage_2014(
    v_room.id,v_window.encounter_id,p_throw_target_actor_id,v_member::text
  ) OR gm_scene.ranged_attack_close_hostile_disadvantage_2014(
    v_room.id,v_window.encounter_id,v_member::text
  );
  v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
    nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
  v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
  v_prof:=2+floor((v_level-1)::numeric/4)::integer;
  v_attack_bonus:=v_dex_mod+v_prof;
  v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_disadvantage THEN 1+floor(random()*20)::integer ELSE NULL END;
  v_natural:=CASE WHEN v_natural_b IS NULL THEN v_natural_a ELSE least(v_natural_a,v_natural_b) END;
  v_attack_total:=v_natural+v_dex_mod+v_prof;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice_sides:=CASE WHEN v_level>=17 THEN 10 WHEN v_level>=11 THEN 8
    WHEN v_level>=5 THEN 6 ELSE 4 END;
  v_dice_count:=CASE WHEN v_critical THEN 2 ELSE 1 END;
  IF v_hit THEN
    FOR v_i IN 1..v_dice_count LOOP
      v_reduction_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_reduction_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_reduction_roll);
    END LOOP;
    v_damage:=greatest(0,v_damage_sum+v_dex_mod);
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_NO_KI');
  END IF;
  v_ki_remaining:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_CHARACTER_MISSING'; END IF;
  v_new_ki_state:=jsonb_build_object('max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_SYNC_FAILED'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
      coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_APPROVED_SHEET_SYNC_FAILED'; END IF;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
      coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
      jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
        'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','damage','target_actor_id',p_throw_target_actor_id,
    'source_actor_id',v_member::text,'amount',v_damage,
    'damage_type',v_window.damage_type,'magical',v_window.magical
  ));
  v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
  v_key:='deflect-missiles:'||p_window_id::text||':throw';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||p_throw_target_actor_id,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
  PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBAT_APPLY_FAILED: %',v_result->>'error_code';
  END IF;
  v_result:=jsonb_build_object(
    'missile_name',v_window.missile_name,'target_actor_id',p_throw_target_actor_id,
    'attack_d20',CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END,
    'attack_total',v_attack_total,'attack_bonus',v_dex_mod+v_prof,
    'target_ac',v_target_ac,'distance_ft',v_distance_ft,
    'normal_range_ft',20,'long_range_ft',60,
    'disadvantage',v_disadvantage,'critical',v_critical,'hit',v_hit,
    'damage_dice_sides',v_dice_sides,'damage_dice',v_damage_dice,
    'damage',v_damage,'damage_type',v_window.damage_type,
    'ki_spent',1,'ki_remaining',v_ki_remaining,
    'combat_result',v_result
  );
  UPDATE gm_combat.deflect_missile_windows_2014
     SET status='thrown',last_decision='throw',result=coalesce(result,'{}'::jsonb)||jsonb_build_object('throw_result',v_result),
         updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status','thrown','window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) TO authenticated;

DO $patch_deflect_idempotency$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)'::regprocedure
  );
  v_old:=E'  IF p_decision IN (''deflect'',''pass'') THEN';
  v_new:=E'  IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL AND (\n'
    ||E'       (p_decision=''deflect'' AND v_window.status IN (''deflected'',''resolved''))\n'
    ||E'       OR (p_decision=''pass'' AND v_window.status=''passed'')\n'
    ||E'       OR (p_decision=''catch'' AND v_window.status=''caught'')\n'
    ||E'       OR (p_decision=''drop'' AND v_window.status=''resolved'')\n'
    ||E'       OR (p_decision=''throw'' AND v_window.status=''thrown'')) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''duplicate'',''window_id'',p_window_id,\n'
    ||E'      ''stage'',v_window.status,''result'',v_window.result);\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_IDEMPOTENCY_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_deflect_idempotency$;

NOTIFY pgrst,'reload schema';
COMMIT;
') THEN\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n        ''error_code'',''DEFLECT_MISSILES_ATTACK_CONTEXT_INVALID'');\n    END IF;\n    SELECT * INTO v_deflect_target FROM gm_combat.combatant_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_deflect_effect->>''target_actor_id'' FOR UPDATE;\n    IF FOUND AND v_deflect_target.actor_type=''player''\n       AND translate(lower(coalesce(v_deflect_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n       AND coalesce(v_deflect_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n       AND (v_deflect_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n       AND v_deflect_target.hit_points>0\n       AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_deflect_target.conditions,''[]''::jsonb)) c(value)\n         WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n           IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n      SELECT * INTO v_deflect_reaction FROM gm_combat.combatant_reaction_states\n       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n         AND actor_id=v_deflect_target.actor_id FOR UPDATE;\n      IF FOUND AND v_deflect_reaction.reaction_available THEN\n        v_deflect_catchable:=coalesce((v_deflect_effect #>> ''{missile_context,missile_catchable}'')::boolean,false);\n        IF jsonb_typeof(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n          SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n            INTO v_deflect_hands_used,v_deflect_two_handed\n            FROM jsonb_array_elements(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n        END IF;\n        v_deflect_window_id:=gen_random_uuid();\n        INSERT INTO gm_combat.deflect_missile_windows_2014(\n          window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n          source_idempotency_key,source_effect,incoming_damage,damage_type,magical,\n          weapon_name,missile_name,catchable,free_hand_available,expected_revision\n        ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_deflect_target.actor_id,\n          coalesce(v_deflect_effect->>''source_actor_id'',''gm:''||p_gm_user_id::text),''gm_effect'',\n          p_idempotency_key,v_deflect_effect,(v_deflect_effect->>''amount'')::integer,\n          lower(v_deflect_effect->>''damage_type''),coalesce((v_deflect_effect #>> ''{missile_context,magical}'')::boolean,false),\n          nullif(v_deflect_effect #>> ''{missile_context,weapon_name}'',''''),v_deflect_effect #>> ''{missile_context,missile_name}'',\n          v_deflect_catchable,(v_deflect_hands_used<2 AND NOT v_deflect_two_handed),p_expected_revision);\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window_id,\n          ''target_actor_id'',v_deflect_target.actor_id,\n          ''damage_held'',(v_deflect_effect->>''amount'')::integer,\n          ''missile_name'',v_deflect_effect #>> ''{missile_context,missile_name}'',\n          ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n            ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n      END IF;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PREFLIGHT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_combat_effects$;

-- Extend and patch the player S-02 weapon receipt owner without replacing newer
-- Extra Attack, Flurry, Sneak Attack, ammunition, and resource synchronization logic.
DO $patch_s02_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );

  v_old:='  v_new_ki_state jsonb;';
  v_new:=v_old||E'\n  v_deflect_triggered boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_free_hand boolean:=false;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_reaction_available boolean:=false;\n  v_deflect_monk_level integer:=0;\n  v_deflect_window_id uuid;\n  v_deflect_revision bigint;\n  v_deflect_pending jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT FOUND OR v_encounter.status<>''active''\n     OR v_encounter.created_by IS NULL THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_S02_ATTACK_ENCOUNTER_NOT_ACTIVE'');\n  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (SELECT 1 FROM gm_combat.deflect_missile_windows_2014 w\n      WHERE w.room_id=p_room_id AND w.encounter_id=p_encounter_id\n        AND w.status IN (''pending'',''deflected'',''caught'')\n        AND w.attack_receipt_id IS DISTINCT FROM p_receipt_id) THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'');\n  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF coalesce((v_attack->>''sneak_attack_applied'')::boolean,false) THEN';
  v_new:=E'  -- S-02 receipts contain only weapon attacks. A positive normal range therefore\n  -- identifies a ranged weapon attack (including a thrown weapon), not a spell attack.\n  IF v_hit AND NOT v_monk_flurry\n     AND coalesce(v_attack->>''range_normal_ft'','''') ~ ''^[1-9][0-9]*$''\n     AND v_target.actor_type=''player''\n     AND translate(lower(coalesce(v_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n     AND coalesce(v_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n     AND (v_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n     AND v_target.hit_points>0\n     AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n       WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n         IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n    SELECT reaction_available INTO v_deflect_reaction_available\n      FROM gm_combat.combatant_reaction_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_target.actor_id FOR UPDATE;\n    IF coalesce(v_deflect_reaction_available,false) THEN\n      v_deflect_monk_level:=(v_target.sheet_snapshot->>''level'')::integer;\n      v_deflect_catchable:=\n        (coalesce((v_attack->>''ammunition_required'')::boolean,false)\n          AND nullif(v_attack->>''ammunition_name'','''') IS NOT NULL)\n        OR coalesce((v_attack->>''thrown_attack'')::boolean,false)\n        OR lower(coalesce(v_attack->>''weapon_name'','''')) IN\n          (''dagger'',''hançer'',''handaxe'',''el baltası'',''light hammer'',''hafif çekiç'',\n           ''dart'',''ok'',''arrow'',''javelin'',''mızrak'',''spear'',''trident'',''üç dişli mızrak'',''net'',''ağ'');\n      IF jsonb_typeof(v_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n        SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n          INTO v_deflect_hands_used,v_deflect_two_handed\n          FROM jsonb_array_elements(v_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n      END IF;\n      v_deflect_free_hand:=(v_deflect_hands_used<2 AND NOT v_deflect_two_handed);\n      v_deflect_triggered:=true;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_TRIGGER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,';
  v_new:='    ''amount'',CASE WHEN v_hit AND NOT v_deflect_triggered THEN v_damage ELSE 0 END,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_HOLD_DAMAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  UPDATE gm_s02.receipts\n     SET v5_combat_applied_at=clock_timestamp(),\n         v5_combat_operation_id=p_operation_id,\n         v5_combat_apply_result=v_result\n   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;';
  v_new:=E'  IF v_deflect_triggered THEN\n    SELECT revision INTO v_deflect_revision FROM gm_combat.encounters\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;\n    v_deflect_window_id:=gen_random_uuid();\n    INSERT INTO gm_combat.deflect_missile_windows_2014(\n      window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n      attack_receipt_id,incoming_damage,damage_type,magical,weapon_name,missile_name,\n      catchable,free_hand_available,expected_revision\n    ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_target.actor_id,p_member_id::text,\n      ''s02_attack'',p_receipt_id,v_damage,v_damage_type,v_magical,\n      coalesce(v_attack->>''weapon_name'',''Menzilli silah''),\n      coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      v_deflect_catchable,v_deflect_free_hand,v_deflect_revision);\n    v_deflect_pending:=jsonb_build_object(\n      ''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n      ''receipt_id'',p_receipt_id,''window_id'',v_deflect_window_id,\n      ''attack_outcome'',''hit'',''attack_result'',v_attack,\n      ''damage_held'',v_damage,''target_actor_id'',v_target.actor_id,\n      ''target_name'',v_target.display_name,\n      ''missile_name'',coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n        ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n    UPDATE gm_s02.receipts\n       SET v5_combat_applied_at=clock_timestamp(),\n           v5_combat_operation_id=p_operation_id,\n           v5_combat_apply_result=v_deflect_pending\n     WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;\n    RETURN v_deflect_pending;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_attack$;

CREATE OR REPLACE FUNCTION public.s02_get_pending_deflect_missiles_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_targets jsonb:='[]'::jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status IN ('pending','deflected','caught')
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',actor_id,'name',display_name,'actor_type',actor_type,
      'armor_class',armor_class
    ) ORDER BY display_name),'[]'::jsonb)
    INTO v_targets
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id<>v_member::text AND hit_points>0;
  RETURN jsonb_build_object(
    'status',v_window.status,'window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),
      CASE WHEN v_window.attacker_actor_id LIKE 'gm:%' THEN 'Oyun Yöneticisi'
           ELSE 'Saldıran yaratık' END),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'weapon_name',v_window.weapon_name,'missile_name',v_window.missile_name,
    'catchable',v_window.catchable AND v_window.free_hand_available,
    'free_hand_available',v_window.free_hand_available,
    'reduction_roll',v_window.reduction_roll,'reduction_total',v_window.reduction_total,
    'damage_after_reduction',v_window.damage_after_reduction,
    'caught',v_window.caught,'result',v_window.result,
    'throw_targets',v_targets
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) TO authenticated;


CREATE OR REPLACE FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_attacker_size integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_attacker_token_count integer;
  v_hostile record;
  v_hostile_size integer;
  v_gap_x integer;
  v_gap_y integer;
BEGIN
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;
  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  IF NOT FOUND OR v_attacker.hit_points<=0 OR v_attacker.actor_type<>'player' THEN
    RETURN false;
  END IF;
  SELECT count(*),min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_attacker_token_count,v_attacker_x,v_attacker_y,v_attacker_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_attacker_actor_id;
  IF v_attacker_token_count<>1 OR v_attacker_x IS NULL OR v_attacker_y IS NULL
     OR lower(coalesce(v_attacker_token->>'kind',''))<>'pc' THEN
    RETURN false;
  END IF;
  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_attacker.sheet_snapshot);
  IF v_attacker_size IS NULL THEN RETURN false; END IF;

  FOR v_hostile IN
    SELECT c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot,
           count(*) token_count,
           min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END) token_x,
           min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END) token_y,
           min(lower(coalesce(e.value->>'kind',''))) token_kind
      FROM gm_combat.combatant_states c
      JOIN LATERAL jsonb_array_elements(v_scene.scene_json->'entities') e(value)
        ON e.value->>'actorId'=c.actor_id
     WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
       AND c.actor_id<>p_attacker_actor_id AND c.hit_points>0
       AND lower(coalesce(e.value->>'kind','')) IN ('enemy','ally','pc')
       AND c.actor_type IN ('player','npc')
     GROUP BY c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot
  LOOP
    IF v_hostile.token_count<>1 OR v_hostile.token_x IS NULL OR v_hostile.token_y IS NULL
       OR (v_hostile.actor_type='player' AND v_hostile.token_kind<>'pc')
       OR (v_hostile.actor_type='npc' AND v_hostile.token_kind='pc')
       OR v_hostile.token_kind<>'enemy' THEN
      CONTINUE;
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_hostile.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) THEN
      CONTINUE;
    END IF;
    v_hostile_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_hostile.actor_type,v_hostile.sheet_snapshot
    );
    IF v_hostile_size IS NULL THEN CONTINUE; END IF;
    v_gap_x:=greatest(0,v_attacker_x-(v_hostile.token_x+v_hostile_size-1),
      v_hostile.token_x-(v_attacker_x+v_attacker_size-1));
    v_gap_y:=greatest(0,v_attacker_y-(v_hostile.token_y+v_hostile_size-1),
      v_hostile.token_y-(v_attacker_y+v_attacker_size-1));
    IF greatest(v_gap_x,v_gap_y)*5<=5
       AND gm_scene.combatant_can_see_actor_2014(
         p_room_id,p_encounter_id,v_hostile.actor_id,p_attacker_actor_id
       ) THEN
      RETURN true;
    END IF;
  END LOOP;
  RETURN false;
END;
$fn$;
ALTER FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_resolve_deflect_missiles_2014(
  p_code text,
  p_invite text,
  p_window_id uuid,
  p_decision text,
  p_throw_target_actor_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_monk gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_character jsonb;
  v_new_ki_state jsonb;
  v_ki_remaining integer;
  v_level integer;
  v_dex integer;
  v_dex_mod integer;
  v_prof integer;
  v_reduction_roll integer;
  v_reduction integer;
  v_damage_after integer;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_status text;
  v_old_role text;
  v_old_deflect_window_id text;
  v_command_id uuid;
  v_operation_id uuid;
  v_request_id uuid;
  v_key text;
  v_digest text;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_count integer;
  v_to_count integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_from_size integer;
  v_to_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_cover jsonb;
  v_target_ac integer;
  v_disadvantage boolean:=false;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_dice_sides integer;
  v_dice_count integer;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_sum integer:=0;
  v_attack_bonus integer;
  v_attack_total integer;
  v_hit boolean:=false;
  v_critical boolean:=false;
  v_i integer;
  v_damage integer:=0;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('deflect','pass','catch','drop','throw') THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','DEFLECT_MISSILES_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_monk FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_monk.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_MONK_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_monk.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[3-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_PLAYER_BINDING_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 3 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_LEVEL_INVALID');
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_monk.conditions,'[]'::jsonb)) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
      IN ('incapacitated','unconscious','paralyzed','petrified','stunned')) THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_INCAPACITATED');
  END IF;

  IF p_decision IN ('deflect','pass') THEN
    IF v_window.status<>'pending' THEN
      IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
        RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
      END IF;
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_WINDOW_ALREADY_RESOLVED');
    END IF;
    IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_REVISION_CHANGED');
    END IF;
    IF p_decision='deflect' THEN
      SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text FOR UPDATE;
      IF NOT FOUND OR NOT v_reaction.reaction_available THEN
        RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_REACTION_UNAVAILABLE');
      END IF;
      v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
        nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
      v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
      v_reduction_roll:=1+floor(random()*10)::integer;
      v_reduction:=greatest(0,v_reduction_roll+v_dex_mod+v_level);
      v_damage_after:=greatest(0,v_window.incoming_damage-v_reduction);
    ELSE
      v_reduction_roll:=0;v_reduction:=0;v_damage_after:=v_window.incoming_damage;
    END IF;

    IF v_window.source_kind='s02_attack' THEN
      v_effect:=jsonb_build_object(
        'type','damage','target_actor_id',v_window.target_actor_id,
        'source_actor_id',v_window.attacker_actor_id,
        'amount',v_damage_after,'damage_type',v_window.damage_type,
        'magical',v_window.magical
      );
    ELSE
      v_effect:=(coalesce(v_window.source_effect,'{}'::jsonb) - 'missile_context')
        ||jsonb_build_object(
          'amount',v_damage_after,
          'magical',coalesce((v_window.source_effect #>> '{missile_context,magical}')::boolean,false)
        );
    END IF;
    v_effects:=jsonb_build_array(v_effect);
    v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
    v_key:='deflect-missiles:'||p_window_id::text||':damage';
    v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
    v_old_role:=current_setting('request.jwt.claim.role',true);
    PERFORM set_config('request.jwt.claim.role','service_role',true);
    v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
    PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
    v_result:=public.gm_v5_apply_combat_effects_v1(
      v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
      v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
      v_key,v_digest,v_effects
    );
    PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
    PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
    IF v_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_result;
    END IF;
    IF p_decision='deflect' THEN
      UPDATE gm_combat.combatant_reaction_states
         SET reaction_available=false,last_spent_at=clock_timestamp(),
             revision=revision+1,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text AND reaction_available=true;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_REACTION_ATOMIC_SPEND_FAILED'; END IF;
    END IF;

    v_status:=CASE WHEN p_decision='pass' THEN 'passed'
      WHEN v_damage_after=0 AND v_window.catchable AND v_window.free_hand_available THEN 'deflected'
      ELSE 'resolved' END;
    v_result:=jsonb_build_object(
      'decision',p_decision,'reduction_roll',v_reduction_roll,
      'reduction_total',v_reduction,'incoming_damage',v_window.incoming_damage,
      'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
      'reaction_spent',p_decision='deflect',
      'catch_available',v_status='deflected',
      'missile_name',v_window.missile_name,
      'combat_result',v_result,
      'resulting_revision',v_result->'resulting_revision'
    );
    IF v_window.source_kind='s02_attack' THEN
      UPDATE gm_s02.receipts
         SET v5_combat_apply_result=jsonb_build_object(
           'contract_version','GM_OWNER_RESULT_V1','status','committed',
           'receipt_id',v_window.attack_receipt_id,
           'original_operation_id',v5_combat_operation_id,
           'attack_outcome','hit','attack_result',result,
           'combat_result',v_result->'combat_result',
           'deflect_missiles',v_result,
           'resulting_revision',v_result->'resulting_revision',
           'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
             'action','query_operation','retry_after_ms',0)
         )
       WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
         AND v5_combat_operation_id IS NOT NULL;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status=v_status,last_decision=p_decision,
           reduction_roll=v_reduction_roll,reduction_total=v_reduction,
           damage_after_reduction=v_damage_after,result=v_result,
           expected_revision=coalesce((v_result->>'resulting_revision')::bigint,v_encounter.revision),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
  END IF;

  IF p_decision IN ('catch','drop') THEN
    IF v_window.status<>'deflected' OR v_window.damage_after_reduction<>0
       OR NOT v_window.catchable OR NOT v_window.free_hand_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_CATCH_NOT_AVAILABLE');
    END IF;
    IF p_decision='catch' THEN
      UPDATE gm_combat.deflect_missile_windows_2014
         SET status='caught',caught=true,last_decision='catch',
             result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',true),
             updated_at=clock_timestamp()
       WHERE window_id=p_window_id;
      RETURN jsonb_build_object('status','caught','window_id',p_window_id,
        'missile_name',v_window.missile_name);
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status='resolved',last_decision='drop',
           result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',false),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status','resolved','window_id',p_window_id,'caught',false);
  END IF;

  -- The caught missile may be thrown as part of the same reaction. Range,
  -- target AC, cover, DEX/proficiency, attack roll, Ki and damage are server-owned.
  IF v_window.status<>'caught' OR NOT v_window.caught
     OR nullif(btrim(coalesce(p_throw_target_actor_id,'')),'') IS NULL
     OR p_throw_target_actor_id=v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_NOT_AVAILABLE');
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=p_throw_target_actor_id FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TARGET_INVALID');
  END IF;
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_window.encounter_id::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_GRID_REQUIRED');
  END IF;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_from_count,v_from_x,v_from_y,v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_to_count,v_to_x,v_to_y,v_to_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_throw_target_actor_id;
  IF coalesce(v_from_count,0)<>1 OR coalesce(v_to_count,0)<>1
     OR v_from_x IS NULL OR v_from_y IS NULL OR v_to_x IS NULL OR v_to_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_NOT_MAPPED');
  END IF;
  IF (v_monk.actor_type='player' AND lower(coalesce(v_from_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='player' AND lower(coalesce(v_to_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='npc' AND lower(coalesce(v_to_token->>'kind',''))='pc') THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_KIND_INVALID');
  END IF;
  v_from_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_monk.sheet_snapshot);
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_ACTOR_SIZE_UNKNOWN');
  END IF;
  v_gap_x:=greatest(0,v_from_x-(v_to_x+v_to_size-1),v_to_x-(v_from_x+v_from_size-1));
  v_gap_y:=greatest(0,v_from_y-(v_to_y+v_to_size-1),v_to_y-(v_from_y+v_from_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_OUT_OF_RANGE',
      'distance_ft',v_distance_ft,'normal_range_ft',20,'long_range_ft',60);
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room.id,v_window.encounter_id,v_member::text,p_throw_target_actor_id
  );
  IF v_cover->>'cover_level'='total' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOTAL_COVER');
  END IF;
  v_disadvantage:=v_distance_ft>20 OR gm_scene.dodge_attack_disadvantage_2014(
    v_room.id,v_window.encounter_id,p_throw_target_actor_id,v_member::text
  ) OR gm_scene.ranged_attack_close_hostile_disadvantage_2014(
    v_room.id,v_window.encounter_id,v_member::text
  );
  v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
    nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
  v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
  v_prof:=2+floor((v_level-1)::numeric/4)::integer;
  v_attack_bonus:=v_dex_mod+v_prof;
  v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_disadvantage THEN 1+floor(random()*20)::integer ELSE NULL END;
  v_natural:=CASE WHEN v_natural_b IS NULL THEN v_natural_a ELSE least(v_natural_a,v_natural_b) END;
  v_attack_total:=v_natural+v_dex_mod+v_prof;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice_sides:=CASE WHEN v_level>=17 THEN 10 WHEN v_level>=11 THEN 8
    WHEN v_level>=5 THEN 6 ELSE 4 END;
  v_dice_count:=CASE WHEN v_critical THEN 2 ELSE 1 END;
  IF v_hit THEN
    FOR v_i IN 1..v_dice_count LOOP
      v_reduction_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_reduction_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_reduction_roll);
    END LOOP;
    v_damage:=greatest(0,v_damage_sum+v_dex_mod);
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_NO_KI');
  END IF;
  v_ki_remaining:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_CHARACTER_MISSING'; END IF;
  v_new_ki_state:=jsonb_build_object('max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_SYNC_FAILED'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
      coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_APPROVED_SHEET_SYNC_FAILED'; END IF;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
      coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
      jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
        'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','damage','target_actor_id',p_throw_target_actor_id,
    'source_actor_id',v_member::text,'amount',v_damage,
    'damage_type',v_window.damage_type,'magical',v_window.magical
  ));
  v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
  v_key:='deflect-missiles:'||p_window_id::text||':throw';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||p_throw_target_actor_id,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
  PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBAT_APPLY_FAILED: %',v_result->>'error_code';
  END IF;
  v_result:=jsonb_build_object(
    'missile_name',v_window.missile_name,'target_actor_id',p_throw_target_actor_id,
    'attack_d20',CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END,
    'attack_total',v_attack_total,'attack_bonus',v_dex_mod+v_prof,
    'target_ac',v_target_ac,'distance_ft',v_distance_ft,
    'normal_range_ft',20,'long_range_ft',60,
    'disadvantage',v_disadvantage,'critical',v_critical,'hit',v_hit,
    'damage_dice_sides',v_dice_sides,'damage_dice',v_damage_dice,
    'damage',v_damage,'damage_type',v_window.damage_type,
    'ki_spent',1,'ki_remaining',v_ki_remaining,
    'combat_result',v_result
  );
  UPDATE gm_combat.deflect_missile_windows_2014
     SET status='thrown',last_decision='throw',result=coalesce(result,'{}'::jsonb)||jsonb_build_object('throw_result',v_result),
         updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status','thrown','window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) TO authenticated;

DO $patch_deflect_idempotency$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)'::regprocedure
  );
  v_old:=E'  IF p_decision IN (''deflect'',''pass'') THEN';
  v_new:=E'  IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL AND (\n'
    ||E'       (p_decision=''deflect'' AND v_window.status IN (''deflected'',''resolved''))\n'
    ||E'       OR (p_decision=''pass'' AND v_window.status=''passed'')\n'
    ||E'       OR (p_decision=''catch'' AND v_window.status=''caught'')\n'
    ||E'       OR (p_decision=''drop'' AND v_window.status=''resolved'')\n'
    ||E'       OR (p_decision=''throw'' AND v_window.status=''thrown'')) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''duplicate'',''window_id'',p_window_id,\n'
    ||E'      ''stage'',v_window.status,''result'',v_window.result);\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_IDEMPOTENCY_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_deflect_idempotency$;

NOTIFY pgrst,'reload schema';
COMMIT;

  ),
  catchable boolean NOT NULL DEFAULT false,
  free_hand_available boolean NOT NULL DEFAULT false,
  expected_revision bigint NOT NULL CHECK (expected_revision >= 1),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','deflected','caught','passed','resolved','thrown')),
  reduction_roll integer CHECK (reduction_roll BETWEEN 0 AND 10),
  reduction_total integer CHECK (reduction_total >= 0),
  damage_after_reduction integer CHECK (damage_after_reduction BETWEEN 0 AND 99999),
  caught boolean NOT NULL DEFAULT false,
  last_decision text,
  result jsonb,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT deflect_missile_encounter_fk
    FOREIGN KEY (encounter_id)
    REFERENCES gm_combat.encounters(encounter_id) ON DELETE CASCADE
);

CREATE UNIQUE INDEX deflect_missile_receipt_unique_2014
  ON gm_combat.deflect_missile_windows_2014(attack_receipt_id)
  WHERE attack_receipt_id IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_effect_key_unique_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,source_idempotency_key)
  WHERE source_idempotency_key IS NOT NULL;
CREATE UNIQUE INDEX deflect_missile_one_open_window_2014
  ON gm_combat.deflect_missile_windows_2014(encounter_id)
  WHERE status IN ('pending','deflected','caught');
CREATE INDEX deflect_missile_target_pending_2014
  ON gm_combat.deflect_missile_windows_2014(room_id,target_actor_id,status,created_at DESC);

ALTER TABLE gm_combat.deflect_missile_windows_2014 OWNER TO postgres;
ALTER TABLE gm_combat.deflect_missile_windows_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_combat.deflect_missile_windows_2014 FROM PUBLIC,anon,authenticated,service_role;
COMMENT ON TABLE gm_combat.deflect_missile_windows_2014 IS
  'Server-owned D&D 5e 2014 Deflect Missiles reaction window. Damage is held until the target Monk resolves the reaction.';

-- Extend the generic V5 damage-owner path for explicitly identified GM/NPC ranged-weapon hits.
-- Existing untagged damage remains unchanged; generic damage is never guessed to be an attack.
DO $patch_combat_effects$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
  );

  v_old:='  v_now timestamptz := clock_timestamp();';
  v_new:=v_old||E'\n  v_deflect_effect jsonb;\n  v_deflect_target gm_combat.combatant_states%ROWTYPE;\n  v_deflect_reaction gm_combat.combatant_reaction_states%ROWTYPE;\n  v_deflect_window gm_combat.deflect_missile_windows_2014%ROWTYPE;\n  v_deflect_level integer;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_window_id uuid;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT EXISTS (SELECT 1 FROM gm_combat.combatant_states WHERE encounter_id=p_encounter_id) THEN\n    RAISE EXCEPTION ''V5_COMBATANT_STATE_NOT_SEEDED'';\n  END IF;';
  v_new:=E'  SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n   WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n     AND status IN (''pending'',''deflected'',''caught'') FOR UPDATE;\n  IF FOUND AND current_setting(''gm_combat.deflect_window_id'',true) IS DISTINCT FROM v_deflect_window.window_id::text\n     AND v_deflect_window.source_idempotency_key IS DISTINCT FROM p_idempotency_key THEN\n    RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n      ''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'',''window_id'',v_deflect_window.window_id);\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PENDING_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- GM ranged-reaction source-key replay must happen before the encounter
  -- revision guard because resolving the defender's reaction advances it.
  v_old:=E'  SELECT * INTO v_encounter FROM gm_combat.encounters\n   WHERE encounter_id=p_encounter_id AND room_id=p_room_id\n   FOR UPDATE;';
  v_new:=E'  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n'
    ||E'    SELECT value INTO v_deflect_effect FROM jsonb_array_elements(p_effects)\n'
    ||E'     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon'' LIMIT 1;\n'
    ||E'    IF v_deflect_effect IS NOT NULL THEN\n'
    ||E'      SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n'
    ||E'       WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n'
    ||E'      IF FOUND THEN\n'
    ||E'        IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n'
    ||E'           OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n'
    ||E'            ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n'
    ||E'        END IF;\n'
    ||E'        IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n'
    ||E'          RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n'
    ||E'            ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'            ''target_actor_id'',v_deflect_window.target_actor_id,\n'
    ||E'            ''damage_held'',v_deflect_window.incoming_damage,''stage'',v_deflect_window.status);\n'
    ||E'        END IF;\n'
    ||E'        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n'
    ||E'          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n'
    ||E'          ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n'
    ||E'      END IF;\n'
    ||E'    END IF;\n'
    ||E'  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_GM_REPLAY_EARLY_LOOKUP_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  FOR v_effect IN SELECT value FROM jsonb_array_elements(p_effects)\n  LOOP';
  v_new:=E'  -- A GM/NPC ranged-weapon hit must be tagged explicitly by the attack resolver.\n  IF nullif(current_setting(''gm_combat.deflect_window_id'',true),'''') IS NULL THEN\n    SELECT value INTO v_deflect_effect\n      FROM jsonb_array_elements(p_effects)\n     WHERE value->>''type''=''damage'' AND value->''missile_context''->>''attack_kind''=''ranged_weapon''\n     LIMIT 1;\n  END IF;\n  IF v_deflect_effect IS NOT NULL THEN\n    SELECT * INTO v_deflect_window FROM gm_combat.deflect_missile_windows_2014\n     WHERE room_id=p_room_id AND source_idempotency_key=p_idempotency_key FOR UPDATE;\n    IF FOUND THEN\n      IF v_deflect_window.source_effect IS DISTINCT FROM v_deflect_effect\n         OR v_deflect_window.target_actor_id IS DISTINCT FROM v_deflect_effect->>''target_actor_id'' THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''conflict'',\n          ''error_code'',''DEFLECT_MISSILES_SOURCE_KEY_REUSED'');\n      END IF;\n      IF v_deflect_window.status IN (''pending'',''deflected'',''caught'') THEN\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n          ''target_actor_id'',v_deflect_window.target_actor_id,\n          ''damage_held'',v_deflect_window.incoming_damage,\n          ''stage'',v_deflect_window.status);\n      END IF;\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''duplicate'',\n        ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window.window_id,\n        ''stage'',v_deflect_window.status,''result'',v_deflect_window.result);\n    END IF;\n    IF jsonb_array_length(p_effects)<>1\n       OR coalesce(v_deflect_effect #>> ''{missile_context,missile_name}'','''')='''' THEN\n      RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''rejected'',\n        ''error_code'',''DEFLECT_MISSILES_ATTACK_CONTEXT_INVALID'');\n    END IF;\n    SELECT * INTO v_deflect_target FROM gm_combat.combatant_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_deflect_effect->>''target_actor_id'' FOR UPDATE;\n    IF FOUND AND v_deflect_target.actor_type=''player''\n       AND translate(lower(coalesce(v_deflect_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n       AND coalesce(v_deflect_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n       AND (v_deflect_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n       AND v_deflect_target.hit_points>0\n       AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_deflect_target.conditions,''[]''::jsonb)) c(value)\n         WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n           IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n      SELECT * INTO v_deflect_reaction FROM gm_combat.combatant_reaction_states\n       WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n         AND actor_id=v_deflect_target.actor_id FOR UPDATE;\n      IF FOUND AND v_deflect_reaction.reaction_available THEN\n        v_deflect_catchable:=coalesce((v_deflect_effect #>> ''{missile_context,missile_catchable}'')::boolean,false);\n        IF jsonb_typeof(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n          SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n            INTO v_deflect_hands_used,v_deflect_two_handed\n            FROM jsonb_array_elements(v_deflect_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n        END IF;\n        v_deflect_window_id:=gen_random_uuid();\n        INSERT INTO gm_combat.deflect_missile_windows_2014(\n          window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n          source_idempotency_key,source_effect,incoming_damage,damage_type,magical,\n          weapon_name,missile_name,catchable,free_hand_available,expected_revision\n        ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_deflect_target.actor_id,\n          coalesce(v_deflect_effect->>''source_actor_id'',''gm:''||p_gm_user_id::text),''gm_effect'',\n          p_idempotency_key,v_deflect_effect,(v_deflect_effect->>''amount'')::integer,\n          lower(v_deflect_effect->>''damage_type''),coalesce((v_deflect_effect #>> ''{missile_context,magical}'')::boolean,false),\n          nullif(v_deflect_effect #>> ''{missile_context,weapon_name}'',''''),v_deflect_effect #>> ''{missile_context,missile_name}'',\n          v_deflect_catchable,(v_deflect_hands_used<2 AND NOT v_deflect_two_handed),p_expected_revision);\n        RETURN jsonb_build_object(''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n          ''feature_key'',''deflect_missiles'',''window_id'',v_deflect_window_id,\n          ''target_actor_id'',v_deflect_target.actor_id,\n          ''damage_held'',(v_deflect_effect->>''amount'')::integer,\n          ''missile_name'',v_deflect_effect #>> ''{missile_context,missile_name}'',\n          ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n            ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n      END IF;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_COMBAT_EFFECT_PREFLIGHT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_combat_effects$;

-- Extend and patch the player S-02 weapon receipt owner without replacing newer
-- Extra Attack, Flurry, Sneak Attack, ammunition, and resource synchronization logic.
DO $patch_s02_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );

  v_old:='  v_new_ki_state jsonb;';
  v_new:=v_old||E'\n  v_deflect_triggered boolean:=false;\n  v_deflect_catchable boolean:=false;\n  v_deflect_free_hand boolean:=false;\n  v_deflect_hands_used integer:=0;\n  v_deflect_two_handed boolean:=false;\n  v_deflect_reaction_available boolean:=false;\n  v_deflect_monk_level integer:=0;\n  v_deflect_window_id uuid;\n  v_deflect_revision bigint;\n  v_deflect_pending jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF NOT FOUND OR v_encounter.status<>''active''\n     OR v_encounter.created_by IS NULL THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''V5_S02_ATTACK_ENCOUNTER_NOT_ACTIVE'');\n  END IF;';
  v_new:=v_old||E'\n  IF EXISTS (SELECT 1 FROM gm_combat.deflect_missile_windows_2014 w\n      WHERE w.room_id=p_room_id AND w.encounter_id=p_encounter_id\n        AND w.status IN (''pending'',''deflected'',''caught'')\n        AND w.attack_receipt_id IS DISTINCT FROM p_receipt_id) THEN\n    RETURN jsonb_build_object(''status'',''conflict'',''error_code'',''DEFLECT_MISSILES_REACTION_PENDING'');\n  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_GUARD_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF coalesce((v_attack->>''sneak_attack_applied'')::boolean,false) THEN';
  v_new:=E'  -- S-02 receipts contain only weapon attacks. A positive normal range therefore\n  -- identifies a ranged weapon attack (including a thrown weapon), not a spell attack.\n  IF v_hit AND NOT v_monk_flurry\n     AND coalesce(v_attack->>''range_normal_ft'','''') ~ ''^[1-9][0-9]*$''\n     AND v_target.actor_type=''player''\n     AND translate(lower(coalesce(v_target.sheet_snapshot->>''class'','''')),''çğıöşü'',''cgiosu'') IN (''monk'',''kesis'')\n     AND coalesce(v_target.sheet_snapshot->>''level'','''') ~ ''^[3-9][0-9]?$''\n     AND (v_target.sheet_snapshot->>''level'')::integer BETWEEN 3 AND 20\n     AND v_target.hit_points>0\n     AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n       WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n         IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n    SELECT reaction_available INTO v_deflect_reaction_available\n      FROM gm_combat.combatant_reaction_states\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id\n       AND actor_id=v_target.actor_id FOR UPDATE;\n    IF coalesce(v_deflect_reaction_available,false) THEN\n      v_deflect_monk_level:=(v_target.sheet_snapshot->>''level'')::integer;\n      v_deflect_catchable:=\n        (coalesce((v_attack->>''ammunition_required'')::boolean,false)\n          AND nullif(v_attack->>''ammunition_name'','''') IS NOT NULL)\n        OR coalesce((v_attack->>''thrown_attack'')::boolean,false)\n        OR lower(coalesce(v_attack->>''weapon_name'','''')) IN\n          (''dagger'',''hançer'',''handaxe'',''el baltası'',''light hammer'',''hafif çekiç'',\n           ''dart'',''ok'',''arrow'',''javelin'',''mızrak'',''spear'',''trident'',''üç dişli mızrak'',''net'',''ağ'');\n      IF jsonb_typeof(v_target.sheet_snapshot #> ''{inventoryState,items}'')=''array'' THEN\n        SELECT count(*) FILTER (WHERE item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'',''shield'')),\n                 coalesce(bool_or(\n                   item.value->>''equippedSlot'' IN (''mainHand'',''offHand'',''rangedWeapon'')\n                   AND (\n                     coalesce((item.value->>''twoHanded'')::boolean,false)\n                     OR coalesce((item.value #>> ''{snapshot,twoHanded}'')::boolean,false)\n                     OR coalesce(item.value #> ''{snapshot,properties}'',''[]''::jsonb) @> ''["2H"]''::jsonb\n                   )\n                 ),false)\n          INTO v_deflect_hands_used,v_deflect_two_handed\n          FROM jsonb_array_elements(v_target.sheet_snapshot #> ''{inventoryState,items}'') item(value);\n      END IF;\n      v_deflect_free_hand:=(v_deflect_hands_used<2 AND NOT v_deflect_two_handed);\n      v_deflect_triggered:=true;\n    END IF;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_TRIGGER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='    ''amount'',CASE WHEN v_hit THEN v_damage ELSE 0 END,';
  v_new:='    ''amount'',CASE WHEN v_hit AND NOT v_deflect_triggered THEN v_damage ELSE 0 END,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_HOLD_DAMAGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  UPDATE gm_s02.receipts\n     SET v5_combat_applied_at=clock_timestamp(),\n         v5_combat_operation_id=p_operation_id,\n         v5_combat_apply_result=v_result\n   WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;';
  v_new:=E'  IF v_deflect_triggered THEN\n    SELECT revision INTO v_deflect_revision FROM gm_combat.encounters\n     WHERE room_id=p_room_id AND encounter_id=p_encounter_id;\n    v_deflect_window_id:=gen_random_uuid();\n    INSERT INTO gm_combat.deflect_missile_windows_2014(\n      window_id,room_id,encounter_id,target_actor_id,attacker_actor_id,source_kind,\n      attack_receipt_id,incoming_damage,damage_type,magical,weapon_name,missile_name,\n      catchable,free_hand_available,expected_revision\n    ) VALUES (v_deflect_window_id,p_room_id,p_encounter_id,v_target.actor_id,p_member_id::text,\n      ''s02_attack'',p_receipt_id,v_damage,v_damage_type,v_magical,\n      coalesce(v_attack->>''weapon_name'',''Menzilli silah''),\n      coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      v_deflect_catchable,v_deflect_free_hand,v_deflect_revision);\n    v_deflect_pending:=jsonb_build_object(\n      ''contract_version'',''GM_OWNER_RESULT_V1'',''status'',''pending_reaction'',\n      ''receipt_id'',p_receipt_id,''window_id'',v_deflect_window_id,\n      ''attack_outcome'',''hit'',''attack_result'',v_attack,\n      ''damage_held'',v_damage,''target_actor_id'',v_target.actor_id,\n      ''target_name'',v_target.display_name,\n      ''missile_name'',coalesce(nullif(v_attack->>''ammunition_name'',''''),nullif(v_attack->>''weapon_name'',''''),''Mermi''),\n      ''retry_policy'',jsonb_build_object(''retryable'',false,''same_command_only'',true,\n        ''action'',''wait_for_defender_reaction'',''retry_after_ms'',null));\n    UPDATE gm_s02.receipts\n       SET v5_combat_applied_at=clock_timestamp(),\n           v5_combat_operation_id=p_operation_id,\n           v5_combat_apply_result=v_deflect_pending\n     WHERE id=p_receipt_id AND room_id=p_room_id AND member_id=p_member_id;\n    RETURN v_deflect_pending;\n  END IF;\n\n'||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_OWNER_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_attack$;

CREATE OR REPLACE FUNCTION public.s02_get_pending_deflect_missiles_2014(
  p_code text,p_invite text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_targets jsonb:='[]'::jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE room_id=v_room.id AND target_actor_id=v_member::text
     AND status IN ('pending','deflected','caught')
   ORDER BY created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status','none'); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',actor_id,'name',display_name,'actor_type',actor_type,
      'armor_class',armor_class
    ) ORDER BY display_name),'[]'::jsonb)
    INTO v_targets
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id<>v_member::text AND hit_points>0;
  RETURN jsonb_build_object(
    'status',v_window.status,'window_id',v_window.window_id,
    'encounter_id',v_window.encounter_id,'expected_revision',v_window.expected_revision,
    'attacker_actor_id',v_window.attacker_actor_id,
    'attacker_name',coalesce((SELECT display_name FROM gm_combat.combatant_states
      WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
        AND actor_id=v_window.attacker_actor_id),
      CASE WHEN v_window.attacker_actor_id LIKE 'gm:%' THEN 'Oyun Yöneticisi'
           ELSE 'Saldıran yaratık' END),
    'incoming_damage',v_window.incoming_damage,'damage_type',v_window.damage_type,
    'weapon_name',v_window.weapon_name,'missile_name',v_window.missile_name,
    'catchable',v_window.catchable AND v_window.free_hand_available,
    'free_hand_available',v_window.free_hand_available,
    'reduction_roll',v_window.reduction_roll,'reduction_total',v_window.reduction_total,
    'damage_after_reduction',v_window.damage_after_reduction,
    'caught',v_window.caught,'result',v_window.result,
    'throw_targets',v_targets
  );
END;
$fn$;

ALTER FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_get_pending_deflect_missiles_2014(text,text) TO authenticated;


CREATE OR REPLACE FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_attacker_size integer;
  v_attacker_x integer;
  v_attacker_y integer;
  v_attacker_token_count integer;
  v_hostile record;
  v_hostile_size integer;
  v_gap_x integer;
  v_gap_y integer;
BEGIN
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=p_room_id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text
     OR jsonb_typeof(v_scene.scene_json->'entities') IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;
  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  IF NOT FOUND OR v_attacker.hit_points<=0 OR v_attacker.actor_type<>'player' THEN
    RETURN false;
  END IF;
  SELECT count(*),min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_attacker_token_count,v_attacker_x,v_attacker_y,v_attacker_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_attacker_actor_id;
  IF v_attacker_token_count<>1 OR v_attacker_x IS NULL OR v_attacker_y IS NULL
     OR lower(coalesce(v_attacker_token->>'kind',''))<>'pc' THEN
    RETURN false;
  END IF;
  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_attacker.sheet_snapshot);
  IF v_attacker_size IS NULL THEN RETURN false; END IF;

  FOR v_hostile IN
    SELECT c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot,
           count(*) token_count,
           min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END) token_x,
           min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END) token_y,
           min(lower(coalesce(e.value->>'kind',''))) token_kind
      FROM gm_combat.combatant_states c
      JOIN LATERAL jsonb_array_elements(v_scene.scene_json->'entities') e(value)
        ON e.value->>'actorId'=c.actor_id
     WHERE c.room_id=p_room_id AND c.encounter_id=p_encounter_id
       AND c.actor_id<>p_attacker_actor_id AND c.hit_points>0
       AND lower(coalesce(e.value->>'kind','')) IN ('enemy','ally','pc')
       AND c.actor_type IN ('player','npc')
     GROUP BY c.actor_id,c.actor_type,c.conditions,c.hit_points,c.sheet_snapshot
  LOOP
    IF v_hostile.token_count<>1 OR v_hostile.token_x IS NULL OR v_hostile.token_y IS NULL
       OR (v_hostile.actor_type='player' AND v_hostile.token_kind<>'pc')
       OR (v_hostile.actor_type='npc' AND v_hostile.token_kind='pc')
       OR v_hostile.token_kind<>'enemy' THEN
      CONTINUE;
    END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(v_hostile.conditions,'[]'::jsonb)) c(value)
       WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
         IN ('incapacitated','unconscious','paralyzed','petrified','stunned')
    ) THEN
      CONTINUE;
    END IF;
    v_hostile_size:=gm_s02.scene_grid_footprint_cells_2014(
      v_hostile.actor_type,v_hostile.sheet_snapshot
    );
    IF v_hostile_size IS NULL THEN CONTINUE; END IF;
    v_gap_x:=greatest(0,v_attacker_x-(v_hostile.token_x+v_hostile_size-1),
      v_hostile.token_x-(v_attacker_x+v_attacker_size-1));
    v_gap_y:=greatest(0,v_attacker_y-(v_hostile.token_y+v_hostile_size-1),
      v_hostile.token_y-(v_attacker_y+v_attacker_size-1));
    IF greatest(v_gap_x,v_gap_y)*5<=5
       AND gm_scene.combatant_can_see_actor_2014(
         p_room_id,p_encounter_id,v_hostile.actor_id,p_attacker_actor_id
       ) THEN
      RETURN true;
    END IF;
  END LOOP;
  RETURN false;
END;
$fn$;
ALTER FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.ranged_attack_close_hostile_disadvantage_2014(uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_resolve_deflect_missiles_2014(
  p_code text,
  p_invite text,
  p_window_id uuid,
  p_decision text,
  p_throw_target_actor_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat,gm_scene
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_window gm_combat.deflect_missile_windows_2014%ROWTYPE;
  v_monk gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_reaction gm_combat.combatant_reaction_states%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_character jsonb;
  v_new_ki_state jsonb;
  v_ki_remaining integer;
  v_level integer;
  v_dex integer;
  v_dex_mod integer;
  v_prof integer;
  v_reduction_roll integer;
  v_reduction integer;
  v_damage_after integer;
  v_effect jsonb;
  v_effects jsonb;
  v_result jsonb;
  v_status text;
  v_old_role text;
  v_old_deflect_window_id text;
  v_command_id uuid;
  v_operation_id uuid;
  v_request_id uuid;
  v_key text;
  v_digest text;
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_from_token jsonb;
  v_to_token jsonb;
  v_from_count integer;
  v_to_count integer;
  v_from_x integer;
  v_from_y integer;
  v_to_x integer;
  v_to_y integer;
  v_from_size integer;
  v_to_size integer;
  v_gap_x integer;
  v_gap_y integer;
  v_distance_ft integer;
  v_cover jsonb;
  v_target_ac integer;
  v_disadvantage boolean:=false;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_dice_sides integer;
  v_dice_count integer;
  v_damage_dice jsonb:='[]'::jsonb;
  v_damage_sum integer:=0;
  v_attack_bonus integer;
  v_attack_total integer;
  v_hit boolean:=false;
  v_critical boolean:=false;
  v_i integer;
  v_damage integer:=0;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_AUTHENTICATED_REQUIRED';
  END IF;
  IF p_window_id IS NULL OR p_decision NOT IN ('deflect','pass','catch','drop','throw') THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_INPUT_INVALID';
  END IF;
  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_DEFLECT_MISSILES_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  SELECT * INTO v_window
    FROM gm_combat.deflect_missile_windows_2014
   WHERE window_id=p_window_id AND room_id=v_room.id
     AND target_actor_id=v_member::text FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','not_found','error_code','DEFLECT_MISSILES_WINDOW_NOT_FOUND');
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active' THEN
    RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_NOT_ACTIVE');
  END IF;
  SELECT * INTO v_monk FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=v_member::text AND actor_type='player' FOR UPDATE;
  IF NOT FOUND OR v_monk.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_MONK_UNAVAILABLE');
  END IF;
  SELECT * INTO v_binding FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
     OR v_monk.source_revision IS DISTINCT FROM v_binding.revision
     OR translate(lower(coalesce(v_binding.approved_sheet->>'class','')),'çğıöşü','cgiosu') NOT IN ('monk','kesis')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[3-9][0-9]?$' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_PLAYER_BINDING_INVALID');
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 3 AND 20 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_LEVEL_INVALID');
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(v_monk.conditions,'[]'::jsonb)) c(value)
    WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))
      IN ('incapacitated','unconscious','paralyzed','petrified','stunned')) THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_INCAPACITATED');
  END IF;

  IF p_decision IN ('deflect','pass') THEN
    IF v_window.status<>'pending' THEN
      IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL THEN
        RETURN jsonb_build_object('status','duplicate','window_id',p_window_id,'result',v_window.result);
      END IF;
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_WINDOW_ALREADY_RESOLVED');
    END IF;
    IF v_encounter.revision IS DISTINCT FROM v_window.expected_revision THEN
      RETURN jsonb_build_object('status','conflict','error_code','DEFLECT_MISSILES_ENCOUNTER_REVISION_CHANGED');
    END IF;
    IF p_decision='deflect' THEN
      SELECT * INTO v_reaction FROM gm_combat.combatant_reaction_states
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text FOR UPDATE;
      IF NOT FOUND OR NOT v_reaction.reaction_available THEN
        RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_REACTION_UNAVAILABLE');
      END IF;
      v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
        nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
      v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
      v_reduction_roll:=1+floor(random()*10)::integer;
      v_reduction:=greatest(0,v_reduction_roll+v_dex_mod+v_level);
      v_damage_after:=greatest(0,v_window.incoming_damage-v_reduction);
    ELSE
      v_reduction_roll:=0;v_reduction:=0;v_damage_after:=v_window.incoming_damage;
    END IF;

    IF v_window.source_kind='s02_attack' THEN
      v_effect:=jsonb_build_object(
        'type','damage','target_actor_id',v_window.target_actor_id,
        'source_actor_id',v_window.attacker_actor_id,
        'amount',v_damage_after,'damage_type',v_window.damage_type,
        'magical',v_window.magical
      );
    ELSE
      v_effect:=(coalesce(v_window.source_effect,'{}'::jsonb) - 'missile_context')
        ||jsonb_build_object(
          'amount',v_damage_after,
          'magical',coalesce((v_window.source_effect #>> '{missile_context,magical}')::boolean,false)
        );
    END IF;
    v_effects:=jsonb_build_array(v_effect);
    v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
    v_key:='deflect-missiles:'||p_window_id::text||':damage';
    v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||v_damage_after::text,'UTF8')),'hex');
    v_old_role:=current_setting('request.jwt.claim.role',true);
    PERFORM set_config('request.jwt.claim.role','service_role',true);
    v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
    PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
    v_result:=public.gm_v5_apply_combat_effects_v1(
      v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
      v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
      v_key,v_digest,v_effects
    );
    PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
    PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
    IF v_result->>'status' NOT IN ('committed','duplicate') THEN
      RETURN v_result;
    END IF;
    IF p_decision='deflect' THEN
      UPDATE gm_combat.combatant_reaction_states
         SET reaction_available=false,last_spent_at=clock_timestamp(),
             revision=revision+1,updated_at=clock_timestamp()
       WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
         AND actor_id=v_member::text AND reaction_available=true;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_REACTION_ATOMIC_SPEND_FAILED'; END IF;
    END IF;

    v_status:=CASE WHEN p_decision='pass' THEN 'passed'
      WHEN v_damage_after=0 AND v_window.catchable AND v_window.free_hand_available THEN 'deflected'
      ELSE 'resolved' END;
    v_result:=jsonb_build_object(
      'decision',p_decision,'reduction_roll',v_reduction_roll,
      'reduction_total',v_reduction,'incoming_damage',v_window.incoming_damage,
      'damage_after_reduction',v_damage_after,'damage_type',v_window.damage_type,
      'reaction_spent',p_decision='deflect',
      'catch_available',v_status='deflected',
      'missile_name',v_window.missile_name,
      'combat_result',v_result,
      'resulting_revision',v_result->'resulting_revision'
    );
    IF v_window.source_kind='s02_attack' THEN
      UPDATE gm_s02.receipts
         SET v5_combat_apply_result=jsonb_build_object(
           'contract_version','GM_OWNER_RESULT_V1','status','committed',
           'receipt_id',v_window.attack_receipt_id,
           'original_operation_id',v5_combat_operation_id,
           'attack_outcome','hit','attack_result',result,
           'combat_result',v_result->'combat_result',
           'deflect_missiles',v_result,
           'resulting_revision',v_result->'resulting_revision',
           'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
             'action','query_operation','retry_after_ms',0)
         )
       WHERE id=v_window.attack_receipt_id AND room_id=v_room.id
         AND v5_combat_operation_id IS NOT NULL;
      IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_ATTACK_RECEIPT_FINALIZE_FAILED'; END IF;
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status=v_status,last_decision=p_decision,
           reduction_roll=v_reduction_roll,reduction_total=v_reduction,
           damage_after_reduction=v_damage_after,result=v_result,
           expected_revision=coalesce((v_result->>'resulting_revision')::bigint,v_encounter.revision),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status',v_status,'window_id',p_window_id,'result',v_result);
  END IF;

  IF p_decision IN ('catch','drop') THEN
    IF v_window.status<>'deflected' OR v_window.damage_after_reduction<>0
       OR NOT v_window.catchable OR NOT v_window.free_hand_available THEN
      RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_CATCH_NOT_AVAILABLE');
    END IF;
    IF p_decision='catch' THEN
      UPDATE gm_combat.deflect_missile_windows_2014
         SET status='caught',caught=true,last_decision='catch',
             result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',true),
             updated_at=clock_timestamp()
       WHERE window_id=p_window_id;
      RETURN jsonb_build_object('status','caught','window_id',p_window_id,
        'missile_name',v_window.missile_name);
    END IF;
    UPDATE gm_combat.deflect_missile_windows_2014
       SET status='resolved',last_decision='drop',
           result=coalesce(result,'{}'::jsonb)||jsonb_build_object('caught',false),
           updated_at=clock_timestamp()
     WHERE window_id=p_window_id;
    RETURN jsonb_build_object('status','resolved','window_id',p_window_id,'caught',false);
  END IF;

  -- The caught missile may be thrown as part of the same reaction. Range,
  -- target AC, cover, DEX/proficiency, attack roll, Ki and damage are server-owned.
  IF v_window.status<>'caught' OR NOT v_window.caught
     OR nullif(btrim(coalesce(p_throw_target_actor_id,'')),'') IS NULL
     OR p_throw_target_actor_id=v_member::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_NOT_AVAILABLE');
  END IF;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id
     AND actor_id=p_throw_target_actor_id FOR UPDATE;
  IF NOT FOUND OR v_target.hit_points<=0 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TARGET_INVALID');
  END IF;
  SELECT * INTO v_scene FROM gm_scene.room_scenes WHERE room_id=v_room.id;
  IF NOT FOUND OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM v_window.encounter_id::text THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_GRID_REQUIRED');
  END IF;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_from_count,v_from_x,v_from_y,v_from_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=v_member::text;
  SELECT count(*),
         min(CASE WHEN e.value->>'x' ~ '^[0-9]+$' THEN (e.value->>'x')::integer END),
         min(CASE WHEN e.value->>'y' ~ '^[0-9]+$' THEN (e.value->>'y')::integer END),
         (jsonb_agg(e.value)->0)
    INTO v_to_count,v_to_x,v_to_y,v_to_token
    FROM jsonb_array_elements(v_scene.scene_json->'entities') e(value)
   WHERE e.value->>'actorId'=p_throw_target_actor_id;
  IF coalesce(v_from_count,0)<>1 OR coalesce(v_to_count,0)<>1
     OR v_from_x IS NULL OR v_from_y IS NULL OR v_to_x IS NULL OR v_to_y IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_NOT_MAPPED');
  END IF;
  IF (v_monk.actor_type='player' AND lower(coalesce(v_from_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='player' AND lower(coalesce(v_to_token->>'kind',''))<>'pc')
     OR (v_target.actor_type='npc' AND lower(coalesce(v_to_token->>'kind',''))='pc') THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOKEN_KIND_INVALID');
  END IF;
  v_from_size:=gm_s02.scene_grid_footprint_cells_2014('player',v_monk.sheet_snapshot);
  v_to_size:=gm_s02.scene_grid_footprint_cells_2014(v_target.actor_type,v_target.sheet_snapshot);
  IF v_from_size IS NULL OR v_to_size IS NULL THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_ACTOR_SIZE_UNKNOWN');
  END IF;
  v_gap_x:=greatest(0,v_from_x-(v_to_x+v_to_size-1),v_to_x-(v_from_x+v_from_size-1));
  v_gap_y:=greatest(0,v_from_y-(v_to_y+v_to_size-1),v_to_y-(v_from_y+v_from_size-1));
  v_distance_ft:=greatest(v_gap_x,v_gap_y)*5;
  IF v_distance_ft>60 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_OUT_OF_RANGE',
      'distance_ft',v_distance_ft,'normal_range_ft',20,'long_range_ft',60);
  END IF;
  v_cover:=gm_scene.cover_between_actors_2014(
    v_room.id,v_window.encounter_id,v_member::text,p_throw_target_actor_id
  );
  IF v_cover->>'cover_level'='total' THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_THROW_TOTAL_COVER');
  END IF;
  v_disadvantage:=v_distance_ft>20 OR gm_scene.dodge_attack_disadvantage_2014(
    v_room.id,v_window.encounter_id,p_throw_target_actor_id,v_member::text
  ) OR gm_scene.ranged_attack_close_hostile_disadvantage_2014(
    v_room.id,v_window.encounter_id,v_member::text
  );
  v_dex:=coalesce(nullif(v_monk.ability_scores->>'dex','')::integer,
    nullif(v_binding.approved_sheet #>> '{abilityScores,dex}','')::integer,10);
  v_dex_mod:=floor((v_dex-10)::numeric/2)::integer;
  v_prof:=2+floor((v_level-1)::numeric/4)::integer;
  v_attack_bonus:=v_dex_mod+v_prof;
  v_target_ac:=v_target.armor_class+coalesce((v_cover->>'ac_bonus')::integer,0);
  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_disadvantage THEN 1+floor(random()*20)::integer ELSE NULL END;
  v_natural:=CASE WHEN v_natural_b IS NULL THEN v_natural_a ELSE least(v_natural_a,v_natural_b) END;
  v_attack_total:=v_natural+v_dex_mod+v_prof;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_attack_total>=v_target_ac);
  v_dice_sides:=CASE WHEN v_level>=17 THEN 10 WHEN v_level>=11 THEN 8
    WHEN v_level>=5 THEN 6 ELSE 4 END;
  v_dice_count:=CASE WHEN v_critical THEN 2 ELSE 1 END;
  IF v_hit THEN
    FOR v_i IN 1..v_dice_count LOOP
      v_reduction_roll:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_reduction_roll;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_reduction_roll);
    END LOOP;
    v_damage:=greatest(0,v_damage_sum+v_dex_mod);
  END IF;

  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki'
   FOR UPDATE;
  IF NOT FOUND OR v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses IS DISTINCT FROM v_level
     OR v_resource.reset_kind IS DISTINCT FROM 'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected','error_code','DEFLECT_MISSILES_NO_KI');
  END IF;
  v_ki_remaining:=v_resource.uses_remaining-1;
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=v_ki_remaining,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member AND feature_key='monk_ki';
  SELECT character INTO v_character FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player' FOR UPDATE;
  IF v_character IS NULL THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_CHARACTER_MISSING'; END IF;
  v_new_ki_state:=jsonb_build_object('max',v_level,'current',v_ki_remaining,'recharge','short_or_long_rest');
  v_character:=jsonb_set(v_character,'{classResources}',
    coalesce(v_character->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true);
  UPDATE public.dnd_players SET character=v_character
   WHERE id=v_member AND room_id=v_room.id AND role='player';
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_PLAYER_SYNC_FAILED'; END IF;
  UPDATE gm_s02.bindings SET approved_sheet=jsonb_set(v_binding.approved_sheet,'{classResources}',
      coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)||jsonb_build_object('monk.ki',v_new_ki_state),true)
   WHERE room_id=v_room.id AND member_id=v_member AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_APPROVED_SHEET_SYNC_FAILED'; END IF;
  UPDATE gm_combat.combatant_states SET resource_snapshot=jsonb_set(
      coalesce(resource_snapshot,'{}'::jsonb),'{monk_ki}',
      jsonb_build_object('current',v_ki_remaining,'maximum',v_level,
        'recharge','short_or_long_rest','last_spent_turn_id',null),true),
      state_revision=state_revision+1,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND encounter_id=v_window.encounter_id AND actor_id=v_member::text;
  IF NOT FOUND THEN RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBATANT_RESOURCE_SYNC_FAILED'; END IF;

  v_effects:=jsonb_build_array(jsonb_build_object(
    'type','damage','target_actor_id',p_throw_target_actor_id,
    'source_actor_id',v_member::text,'amount',v_damage,
    'damage_type',v_window.damage_type,'magical',v_window.magical
  ));
  v_command_id:=gen_random_uuid();v_operation_id:=gen_random_uuid();v_request_id:=gen_random_uuid();
  v_key:='deflect-missiles:'||p_window_id::text||':throw';
  v_digest:='sha256:'||encode(sha256(convert_to(v_key||':'||p_throw_target_actor_id,'UTF8')),'hex');
  v_old_role:=current_setting('request.jwt.claim.role',true);
  PERFORM set_config('request.jwt.claim.role','service_role',true);
  v_old_deflect_window_id:=nullif(current_setting('gm_combat.deflect_window_id',true),'');
  PERFORM set_config('gm_combat.deflect_window_id',p_window_id::text,true);
  v_result:=public.gm_v5_apply_combat_effects_v1(
    v_room.id,v_encounter.world_id,v_encounter.campaign_id,v_window.encounter_id,
    v_encounter.revision,v_encounter.created_by,v_command_id,v_operation_id,v_request_id,
    v_key,v_digest,v_effects
  );
  PERFORM set_config('gm_combat.deflect_window_id',coalesce(v_old_deflect_window_id,''),true);
  PERFORM set_config('request.jwt.claim.role',coalesce(nullif(v_old_role,''),'authenticated'),true);
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_THROW_COMBAT_APPLY_FAILED: %',v_result->>'error_code';
  END IF;
  v_result:=jsonb_build_object(
    'missile_name',v_window.missile_name,'target_actor_id',p_throw_target_actor_id,
    'attack_d20',CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
      ELSE jsonb_build_array(v_natural_a,v_natural_b) END,
    'attack_total',v_attack_total,'attack_bonus',v_dex_mod+v_prof,
    'target_ac',v_target_ac,'distance_ft',v_distance_ft,
    'normal_range_ft',20,'long_range_ft',60,
    'disadvantage',v_disadvantage,'critical',v_critical,'hit',v_hit,
    'damage_dice_sides',v_dice_sides,'damage_dice',v_damage_dice,
    'damage',v_damage,'damage_type',v_window.damage_type,
    'ki_spent',1,'ki_remaining',v_ki_remaining,
    'combat_result',v_result
  );
  UPDATE gm_combat.deflect_missile_windows_2014
     SET status='thrown',last_decision='throw',result=coalesce(result,'{}'::jsonb)||jsonb_build_object('throw_result',v_result),
         updated_at=clock_timestamp()
   WHERE window_id=p_window_id;
  RETURN jsonb_build_object('status','thrown','window_id',p_window_id,'result',v_result);
END;
$fn$;

ALTER FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text) TO authenticated;

DO $patch_deflect_idempotency$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_resolve_deflect_missiles_2014(text,text,uuid,text,text)'::regprocedure
  );
  v_old:=E'  IF p_decision IN (''deflect'',''pass'') THEN';
  v_new:=E'  IF v_window.last_decision=p_decision AND v_window.result IS NOT NULL AND (\n'
    ||E'       (p_decision=''deflect'' AND v_window.status IN (''deflected'',''resolved''))\n'
    ||E'       OR (p_decision=''pass'' AND v_window.status=''passed'')\n'
    ||E'       OR (p_decision=''catch'' AND v_window.status=''caught'')\n'
    ||E'       OR (p_decision=''drop'' AND v_window.status=''resolved'')\n'
    ||E'       OR (p_decision=''throw'' AND v_window.status=''thrown'')) THEN\n'
    ||E'    RETURN jsonb_build_object(''status'',''duplicate'',''window_id'',p_window_id,\n'
    ||E'      ''stage'',v_window.status,''result'',v_window.result);\n'
    ||E'  END IF;\n\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'DEFLECT_MISSILES_IDEMPOTENCY_PATCH_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_deflect_idempotency$;

NOTIFY pgrst,'reload schema';
COMMIT;
