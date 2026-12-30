-- Typed, target-revision-bound V5 spell roll receipts.
BEGIN;

CREATE TABLE IF NOT EXISTS gm_s02.spell_roll_receipts (
  receipt_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  parent_receipt_id uuid NOT NULL REFERENCES gm_s02.receipts(id) ON DELETE CASCADE,
  room_id uuid NOT NULL,
  member_id uuid NOT NULL,
  encounter_id uuid NOT NULL,
  encounter_revision bigint NOT NULL CHECK (encounter_revision > 0),
  sheet_revision bigint NOT NULL CHECK (sheet_revision > 0),
  turn_no integer NOT NULL CHECK (turn_no >= 0),
  spell_id text NOT NULL CHECK (spell_id ~ '^[a-z0-9_]{1,100}$'),
  effect_id text NOT NULL CHECK (effect_id ~ '^[a-z0-9_]{1,120}$'),
  kind text NOT NULL CHECK (kind IN ('attack','damage','saving_throw')),
  scope text NOT NULL CHECK (scope IN ('target','effect','attack_instance')),
  target_actor_id text NOT NULL,
  target_state_revision bigint NOT NULL CHECK (target_state_revision > 0),
  attack_instance_id text,
  ability text,
  save_dc integer,
  natural_roll integer CHECK (natural_roll IS NULL OR natural_roll BETWEEN 1 AND 20),
  total integer CHECK (total IS NULL OR total BETWEEN 0 AND 100000),
  dice jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(dice)='array'),
  dice_expression text,
  critical boolean,
  success boolean,
  operation_id uuid,
  request_digest text,
  applied_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT spell_roll_receipts_kind_shape_v1 CHECK (
    CASE kind
      WHEN 'attack' THEN
        (scope='attack_instance' AND attack_instance_id IS NOT NULL
          AND natural_roll IS NOT NULL AND total IS NOT NULL) IS TRUE
      WHEN 'damage' THEN
        (scope IN ('target','effect','attack_instance')
          AND (scope<>'attack_instance' OR attack_instance_id IS NOT NULL)
          AND dice_expression IS NOT NULL AND critical IS NOT NULL AND total IS NOT NULL) IS TRUE
      WHEN 'saving_throw' THEN
        (scope='target' AND ability IS NOT NULL AND ability IN ('str','dex','con','int','wis','cha')
          AND save_dc IS NOT NULL AND save_dc BETWEEN 1 AND 40
          AND total IS NOT NULL AND natural_roll IS NOT NULL AND success IS NOT NULL) IS TRUE
      ELSE false
    END
  ),
  CONSTRAINT spell_roll_receipts_operation_binding_v1 CHECK (
    (operation_id IS NULL AND request_digest IS NULL AND applied_at IS NULL) OR
    (operation_id IS NOT NULL AND request_digest IS NOT NULL
      AND request_digest ~ '^sha256:[0-9a-f]{64}$' AND applied_at IS NOT NULL)
  ),  CONSTRAINT spell_roll_receipts_unique_v1 UNIQUE
    (parent_receipt_id,kind,effect_id,scope,target_actor_id,attack_instance_id)
);

CREATE INDEX IF NOT EXISTS spell_roll_receipts_parent_idx
  ON gm_s02.spell_roll_receipts(parent_receipt_id,kind,effect_id);

REVOKE ALL ON TABLE gm_s02.spell_roll_receipts FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.project_spell_roll_receipts_v2()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,gm_s02,gm_combat
AS $fn$
DECLARE
  v_encounter_id uuid;
  v_revision bigint;
  v_target_id text;
  v_target_revision bigint;
  v_spell_id text;
  v_effect_id text;
  v_damage_effect_id text;
  v_attack_instance_id text;
  v_hit boolean;
BEGIN
  IF NEW.result->>'roll_kind' IS DISTINCT FROM 'spell_attack' THEN
    RETURN NEW;
  END IF;
  v_encounter_id := (NEW.result->>'encounter_id')::uuid;
  v_revision := (NEW.result->>'encounter_revision')::bigint;
  v_target_id := NEW.result->>'target_actor_id';
  v_spell_id := NEW.result->>'spell_id';
  v_effect_id := NEW.result->>'effect_id';
  v_damage_effect_id := NEW.result->>'damage_effect_id';
  v_hit := coalesce((NEW.result->>'hit')::boolean,false);
  v_attack_instance_id := v_effect_id||':attack:1';

  SELECT state_revision INTO v_target_revision
    FROM gm_combat.combatant_states
   WHERE room_id=NEW.room_id AND encounter_id=v_encounter_id
     AND actor_id=v_target_id;
  IF v_target_revision IS NULL THEN
    RAISE EXCEPTION 'S02_SPELL_ROLL_TARGET_REVISION_MISSING';
  END IF;

  INSERT INTO gm_s02.spell_roll_receipts(
    parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
    sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,
    target_state_revision,attack_instance_id,natural_roll,total,dice
  ) VALUES (
    NEW.id,NEW.room_id,NEW.member_id,v_encounter_id,v_revision,
    (NEW.result->>'sheet_revision')::bigint,NEW.turn_no,v_spell_id,v_effect_id,
    'attack','attack_instance',v_target_id,v_target_revision,
    v_attack_instance_id,(NEW.result->>'natural')::integer,
    (NEW.result->>'total')::integer,coalesce(NEW.result->'dice','[]'::jsonb)
  );

  IF v_hit THEN
    INSERT INTO gm_s02.spell_roll_receipts(
      parent_receipt_id,room_id,member_id,encounter_id,encounter_revision,
      sheet_revision,turn_no,spell_id,effect_id,kind,scope,target_actor_id,
      target_state_revision,attack_instance_id,total,dice,dice_expression,critical
    ) VALUES (
      NEW.id,NEW.room_id,NEW.member_id,v_encounter_id,v_revision,
      (NEW.result->>'sheet_revision')::bigint,NEW.turn_no,v_spell_id,v_damage_effect_id,
      'damage','attack_instance',v_target_id,v_target_revision,
      v_attack_instance_id,(NEW.result->>'damage_total')::integer,
      coalesce(NEW.result->'damage_dice','[]'::jsonb),
      NEW.result->>'damage_dice_formula',(NEW.result->>'critical')::boolean
    );
  END IF;
  RETURN NEW;
END;
$fn$;

ALTER FUNCTION gm_s02.project_spell_roll_receipts_v2() OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.project_spell_roll_receipts_v2() FROM PUBLIC,anon,authenticated,service_role;

DROP TRIGGER IF EXISTS s02_spell_roll_receipts_project_v2 ON gm_s02.receipts;
CREATE TRIGGER s02_spell_roll_receipts_project_v2
AFTER INSERT ON gm_s02.receipts
FOR EACH ROW EXECUTE FUNCTION gm_s02.project_spell_roll_receipts_v2();

CREATE OR REPLACE FUNCTION public.gm_v5_cast_spell_owner_v2(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_gm_user_id uuid,p_caster_member_id uuid,p_command_id uuid,p_operation_id uuid,p_request_id uuid,
  p_idempotency_key text,p_request_digest text,p_spell_id text,p_slot_level integer,
  p_components_validated boolean,p_attack_results jsonb,p_effects jsonb,p_s02_receipt_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_parent gm_s02.receipts%ROWTYPE;
  v_roll jsonb;
  v_target_id text;
  v_attack_child gm_s02.spell_roll_receipts%ROWTYPE;
  v_damage_child gm_s02.spell_roll_receipts%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_child_count integer;
  v_expected_child_count integer;
  v_result jsonb;
BEGIN
  -- Non-S-02 and direct healing routes retain the established owner contract.
  IF p_s02_receipt_id IS NULL THEN
    RETURN public.gm_v5_cast_spell_owner_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,
      p_expected_revision,p_expected_character_revision,p_expected_turn_revision,
      p_gm_user_id,p_caster_member_id,p_command_id,p_operation_id,p_request_id,
      p_idempotency_key,p_request_digest,p_spell_id,p_slot_level,
      p_components_validated,p_attack_results,p_effects,p_s02_receipt_id
    );
  END IF;

  SELECT * INTO v_parent
    FROM gm_s02.receipts
   WHERE id=p_s02_receipt_id AND room_id=p_room_id AND member_id=p_caster_member_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_RECEIPT_NOT_FOUND');
  END IF;

  -- Exact replay of an already committed parent delegates to the legacy owner.
  -- The child rows, when present, must carry the very same operation and digest.
  IF v_parent.spell_cast_applied_at IS NOT NULL THEN
    IF v_parent.spell_cast_operation_id IS DISTINCT FROM p_operation_id THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','S02_SPELL_ATTACK_RECEIPT_ALREADY_CONSUMED');
    END IF;
    IF v_parent.spell_cast_request_digest IS DISTINCT FROM p_request_digest THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','S02_SPELL_ATTACK_OPERATION_DIGEST_MISMATCH');
    END IF;
    IF EXISTS (
      SELECT 1 FROM gm_s02.spell_roll_receipts child
       WHERE child.parent_receipt_id=p_s02_receipt_id
         AND (child.operation_id IS DISTINCT FROM p_operation_id
           OR child.request_digest IS DISTINCT FROM p_request_digest
           OR child.applied_at IS NULL)
    ) THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','S02_SPELL_ROLL_RECEIPT_OPERATION_BINDING_MISMATCH');
    END IF;
    RETURN public.gm_v5_cast_spell_owner_v1(
      p_room_id,p_world_id,p_campaign_id,p_encounter_id,
      p_expected_revision,p_expected_character_revision,p_expected_turn_revision,
      p_gm_user_id,p_caster_member_id,p_command_id,p_operation_id,p_request_id,
      p_idempotency_key,p_request_digest,p_spell_id,p_slot_level,
      p_components_validated,p_attack_results,p_effects,p_s02_receipt_id
    );
  END IF;

  IF v_parent.consumed_at IS NULL OR v_parent.expires_at<=clock_timestamp() THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ATTACK_RECEIPT_INVALID');
  END IF;
  v_roll:=v_parent.result;
  IF v_roll->>'roll_kind'<>'spell_attack'
     OR v_roll->>'spell_id' IS DISTINCT FROM p_spell_id
     OR v_roll->>'encounter_id' IS DISTINCT FROM p_encounter_id::text
     OR (v_roll->>'encounter_revision')::bigint IS DISTINCT FROM p_expected_revision
     OR (v_roll->>'sheet_revision')::bigint IS DISTINCT FROM p_expected_character_revision
     OR (v_roll->>'slot_level')::integer IS DISTINCT FROM p_slot_level THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ROLL_PARENT_BINDING_INVALID');
  END IF;

  v_target_id:=v_roll->>'target_actor_id';
  SELECT * INTO v_attack_child
    FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_receipt_id
     AND room_id=p_room_id AND member_id=p_caster_member_id
     AND kind='attack'
   FOR UPDATE;
  IF NOT FOUND OR v_attack_child.effect_id IS DISTINCT FROM v_roll->>'effect_id'
     OR v_attack_child.spell_id IS DISTINCT FROM p_spell_id
     OR v_attack_child.encounter_id IS DISTINCT FROM p_encounter_id
     OR v_attack_child.encounter_revision IS DISTINCT FROM p_expected_revision
     OR v_attack_child.sheet_revision IS DISTINCT FROM p_expected_character_revision
     OR v_attack_child.target_actor_id IS DISTINCT FROM v_target_id
     OR v_attack_child.scope<>'attack_instance'
     OR v_attack_child.attack_instance_id IS DISTINCT FROM (v_roll->>'effect_id'||':attack:1')
     OR v_attack_child.natural_roll IS DISTINCT FROM (v_roll->>'natural')::integer
     OR v_attack_child.total IS DISTINCT FROM (v_roll->>'total')::integer THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_TYPED_RECEIPT_INVALID');
  END IF;

  -- Hold the exact target row lock across the legacy atomic cast. This prevents
  -- a movement/status/HP change between typed-receipt validation and damage commit.
  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=v_target_id
   FOR UPDATE;
  IF NOT FOUND OR v_target.armor_class IS DISTINCT FROM (v_roll->>'target_ac')::integer
     OR v_target.hit_points<=0
     OR v_target.state_revision IS DISTINCT FROM v_attack_child.target_state_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','S02_SPELL_ATTACK_TARGET_SNAPSHOT_CHANGED');
  END IF;

  v_expected_child_count:=CASE WHEN coalesce((v_roll->>'hit')::boolean,false) THEN 2 ELSE 1 END;
  SELECT count(*) INTO v_child_count
    FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=p_s02_receipt_id
     AND room_id=p_room_id AND member_id=p_caster_member_id;
  IF v_child_count<>v_expected_child_count THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','rejected',
      'error_code','S02_SPELL_ROLL_RECEIPT_SET_INVALID');
  END IF;

  IF coalesce((v_roll->>'hit')::boolean,false) THEN
    SELECT * INTO v_damage_child
      FROM gm_s02.spell_roll_receipts
     WHERE parent_receipt_id=p_s02_receipt_id
       AND room_id=p_room_id AND member_id=p_caster_member_id
       AND kind='damage'
     FOR UPDATE;
    IF NOT FOUND OR v_damage_child.effect_id IS DISTINCT FROM v_roll->>'damage_effect_id'
       OR v_damage_child.spell_id IS DISTINCT FROM p_spell_id
       OR v_damage_child.encounter_id IS DISTINCT FROM p_encounter_id
       OR v_damage_child.encounter_revision IS DISTINCT FROM p_expected_revision
       OR v_damage_child.sheet_revision IS DISTINCT FROM p_expected_character_revision
       OR v_damage_child.target_actor_id IS DISTINCT FROM v_target_id
       OR v_damage_child.target_state_revision IS DISTINCT FROM v_attack_child.target_state_revision
       OR v_damage_child.scope<>'attack_instance'
       OR v_damage_child.attack_instance_id IS DISTINCT FROM v_attack_child.attack_instance_id
       OR v_damage_child.total IS DISTINCT FROM (v_roll->>'damage_total')::integer
       OR v_damage_child.dice_expression IS DISTINCT FROM v_roll->>'damage_dice_formula'
       OR v_damage_child.critical IS DISTINCT FROM (v_roll->>'critical')::boolean THEN
      RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
        'error_code','S02_SPELL_DAMAGE_TYPED_RECEIPT_INVALID');
    END IF;
  END IF;

  -- The original owner still validates the full S-02 receipt, action economy,
  -- slot availability, attack total, and commits HP/events atomically.
  v_result:=public.gm_v5_cast_spell_owner_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,
    p_expected_revision,p_expected_character_revision,p_expected_turn_revision,
    p_gm_user_id,p_caster_member_id,p_command_id,p_operation_id,p_request_id,
    p_idempotency_key,p_request_digest,p_spell_id,p_slot_level,
    p_components_validated,p_attack_results,p_effects,p_s02_receipt_id
  );
  IF v_result->>'status' NOT IN ('committed','duplicate') THEN
    RETURN v_result;
  END IF;

  UPDATE gm_s02.spell_roll_receipts
     SET operation_id=p_operation_id,
         request_digest=p_request_digest,
         applied_at=clock_timestamp()
   WHERE parent_receipt_id=p_s02_receipt_id
     AND room_id=p_room_id AND member_id=p_caster_member_id
     AND operation_id IS NULL AND request_digest IS NULL AND applied_at IS NULL;

  RETURN v_result||jsonb_build_object(
    'typed_spell_roll_receipt_ids',
    (SELECT coalesce(jsonb_agg(receipt_id ORDER BY kind,effect_id),'[]'::jsonb)
       FROM gm_s02.spell_roll_receipts
      WHERE parent_receipt_id=p_s02_receipt_id AND room_id=p_room_id AND member_id=p_caster_member_id)
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_cast_spell_owner_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid)
  OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_cast_spell_owner_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_cast_spell_owner_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,uuid,uuid,uuid,uuid,text,text,text,integer,boolean,jsonb,jsonb,uuid)
  TO service_role;

CREATE OR REPLACE FUNCTION public.gm_v5_get_spell_engine_context_v2(
  p_room_id uuid,p_world_id uuid,p_campaign_id uuid,p_encounter_id uuid,
  p_expected_revision bigint,p_expected_character_revision bigint,p_expected_turn_revision bigint,
  p_caster_member_id uuid,p_spell_id text,p_slot_level integer,p_s02_receipt_id uuid,
  p_operation_id uuid,p_request_digest text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_base jsonb;
  v_parent uuid;
  v_result jsonb;
  v_target_id text;
  v_target_revision bigint;
  v_expected_count integer;
  v_count integer;
  v_rolls jsonb;
BEGIN
  v_base:=public.gm_v5_get_spell_engine_context_v1(
    p_room_id,p_world_id,p_campaign_id,p_encounter_id,
    p_expected_revision,p_expected_character_revision,p_expected_turn_revision,
    p_caster_member_id,p_spell_id,p_slot_level,p_s02_receipt_id,p_operation_id,p_request_digest
  );
  IF v_base->>'status'<>'ready' THEN RETURN v_base; END IF;

  v_parent:=(v_base->'receipt'->>'id')::uuid;
  v_result:=v_base->'receipt'->'result';
  v_target_id:=v_result->>'target_actor_id';
  v_target_revision:=(v_base->'target_state'->>'state_revision')::bigint;
  v_expected_count:=CASE WHEN coalesce((v_result->>'hit')::boolean,false) THEN 2 ELSE 1 END;

  SELECT count(*) INTO v_count FROM gm_s02.spell_roll_receipts
   WHERE parent_receipt_id=v_parent AND room_id=p_room_id AND member_id=p_caster_member_id;
  IF v_count<>v_expected_count THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_ROLL_RECEIPT_SET_INCOMPLETE');
  END IF;
  IF EXISTS (
    SELECT 1 FROM gm_s02.spell_roll_receipts child
     WHERE child.parent_receipt_id=v_parent AND child.room_id=p_room_id
       AND child.member_id=p_caster_member_id
       AND (child.spell_id IS DISTINCT FROM p_spell_id
         OR child.encounter_id IS DISTINCT FROM p_encounter_id
         OR child.encounter_revision IS DISTINCT FROM p_expected_revision
         OR child.sheet_revision IS DISTINCT FROM p_expected_character_revision
         OR child.target_actor_id IS DISTINCT FROM v_target_id
         OR child.target_state_revision IS DISTINCT FROM v_target_revision
         OR (child.operation_id IS NOT NULL AND
           (child.operation_id IS DISTINCT FROM p_operation_id OR
            child.request_digest IS DISTINCT FROM p_request_digest OR child.applied_at IS NULL))
         OR (child.operation_id IS NULL AND
           (child.request_digest IS NOT NULL OR child.applied_at IS NOT NULL)))
  ) THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_ROLL_RECEIPT_BINDING_MISMATCH');
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gm_s02.spell_roll_receipts
     WHERE parent_receipt_id=v_parent AND kind='attack'
       AND effect_id=v_result->>'effect_id'
       AND attack_instance_id=v_result->>'effect_id'||':attack:1'
       AND target_actor_id=v_target_id
       AND natural_roll=(v_result->>'natural')::integer
       AND total=(v_result->>'total')::integer
  ) THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_ROLL_ATTACK_RECEIPT_MISMATCH');
  END IF;
  IF v_expected_count=2 AND NOT EXISTS (
    SELECT 1 FROM gm_s02.spell_roll_receipts
     WHERE parent_receipt_id=v_parent AND kind='damage'
       AND effect_id=v_result->>'damage_effect_id'
       AND target_actor_id=v_target_id
       AND total=(v_result->>'damage_total')::integer
       AND dice_expression=v_result->>'damage_dice_formula'
       AND critical=(v_result->>'critical')::boolean
  ) THEN
    RETURN jsonb_build_object('status','conflict','error_code','SPELL_ROLL_DAMAGE_RECEIPT_MISMATCH');
  END IF;

  SELECT jsonb_agg(jsonb_build_object(
    'receipt_id',receipt_id,'parent_receipt_id',parent_receipt_id,
    'room_id',room_id,'member_id',member_id,'encounter_id',encounter_id,
    'encounter_revision',encounter_revision,'sheet_revision',sheet_revision,'turn_no',turn_no,
    'spell_id',spell_id,'effect_id',effect_id,'kind',kind,'scope',scope,
    'target_id',target_actor_id,'target_state_revision',target_state_revision,
    'attack_instance_id',attack_instance_id,'ability',ability,'dc',save_dc,
    'natural',natural_roll,'total',total,'dice',dice,'dice_expression',dice_expression,
    'critical',critical,'success',success,'operation_id',operation_id,
    'request_digest',request_digest,'applied_at',applied_at
  ) ORDER BY kind,effect_id) INTO v_rolls
  FROM gm_s02.spell_roll_receipts
  WHERE parent_receipt_id=v_parent AND room_id=p_room_id AND member_id=p_caster_member_id;

  RETURN v_base||jsonb_build_object('roll_receipts',coalesce(v_rolls,'[]'::jsonb));
END;
$fn$;

ALTER FUNCTION public.gm_v5_get_spell_engine_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_spell_engine_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_spell_engine_context_v2(uuid,uuid,uuid,uuid,bigint,bigint,bigint,uuid,text,integer,uuid,uuid,text)
  TO service_role;

COMMIT;