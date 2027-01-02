-- D&D 5e 2014 Rogue Stroke of Luck (level 20).
-- Once per short or long rest: turn one missed attack into a hit OR treat a failed
-- ability-check d20 as a 20. Saving throws are never eligible. Attack damage and
-- eligible Sneak Attack dice are rolled server-side before the V5 receipt is applied.
BEGIN;

ALTER TABLE gm_s02.class_feature_resources
  DROP CONSTRAINT IF EXISTS class_feature_resources_feature_key_check;
ALTER TABLE gm_s02.class_feature_resources
  ADD CONSTRAINT class_feature_resources_feature_key_check
  CHECK (feature_key IN (
    'second_wind','barbarian_rage','monk_ki','fighter_action_surge',
    'bardic_inspiration','rogue_stroke_of_luck'
  ));

CREATE TABLE IF NOT EXISTS gm_s02.rogue_stroke_of_luck_decisions_2014 (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  member_id uuid NOT NULL,
  request_id uuid NOT NULL,
  receipt_id uuid NOT NULL,
  request_digest text NOT NULL CHECK (request_digest ~ '^sha256:[0-9a-f]{64}$'),
  result jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(room_id,member_id,request_id),
  UNIQUE(room_id,member_id,receipt_id)
);
ALTER TABLE gm_s02.rogue_stroke_of_luck_decisions_2014 OWNER TO postgres;
ALTER TABLE gm_s02.rogue_stroke_of_luck_decisions_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.rogue_stroke_of_luck_decisions_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_rogue_stroke_of_luck_2014(
  p_code text,
  p_invite text,
  p_request_id uuid,
  p_receipt_id uuid,
  p_decision text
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
  v_receipt gm_s02.receipts%ROWTYPE;
  v_permit gm_s02.permits%ROWTYPE;
  v_request gm_s02.roll_requests%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_player public.dnd_players%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_turn gm_combat.turn_economy%ROWTYPE;
  v_weapon jsonb;
  v_properties jsonb;
  v_attack jsonb;
  v_new_result jsonb;
  v_request_result jsonb;
  v_result jsonb;
  v_existing gm_s02.rogue_stroke_of_luck_decisions_2014%ROWTYPE;
  v_digest text;
  v_class text;
  v_level integer;
  v_total integer;
  v_dc integer;
  v_modifier integer;
  v_natural integer;
  v_formula text;
  v_dice_match text[];
  v_dice_count integer;
  v_dice_sides integer;
  v_die integer;
  v_i integer;
  v_dice jsonb:='[]'::jsonb;
  v_damage_sum integer:=0;
  v_damage_flat integer:=0;
  v_damage_total integer:=0;
  v_sneak_count integer:=0;
  v_sneak_sum integer:=0;
  v_sneak_dice jsonb:='[]'::jsonb;
  v_finesse boolean:=false;
  v_ranged boolean:=false;
  v_sneak_eligible boolean:=false;
  v_sneak_applied boolean:=false;
  v_remaining integer;
  v_resource_json jsonb;
  v_class_resources jsonb;
  v_encounter_id uuid;
  v_message text;
BEGIN
  IF auth.role() IS DISTINCT FROM 'authenticated'
     OR auth.uid() IS NULL THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_AUTHENTICATED_USER_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_receipt_id IS NULL
     OR p_decision NOT IN ('attack_hit','ability_success') THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_INPUT_INVALID';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'S02_ROOM_INVITE_INVALID';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=auth.uid();

  PERFORM pg_advisory_xact_lock(hashtextextended('gm_combat:room:'||v_room.id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'rogue-stroke-of-luck:'||v_room.id::text||':'||v_member::text,0));

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_ROGUE_STROKE_APPROVED_SHEET_REQUIRED');
  END IF;

  v_class:=translate(lower(coalesce(v_binding.approved_sheet->>'class',
    v_binding.approved_sheet->>'className','')),'çğıöşü','cgiosu');
  IF v_class NOT IN ('rogue','duzenbaz')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$'
     OR (v_binding.approved_sheet->>'level')::integer<>20 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_ROGUE_STROKE_LEVEL_20_REQUIRED');
  END IF;
  v_level:=20;

  v_digest:='sha256:'||encode(sha256(convert_to(jsonb_build_object(
    'receipt_id',p_receipt_id,'decision',p_decision
  )::text,'UTF8')),'hex');
  SELECT * INTO v_existing
    FROM gm_s02.rogue_stroke_of_luck_decisions_2014
   WHERE room_id=v_room.id AND member_id=v_member
     AND request_id=p_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>v_digest THEN
      RETURN jsonb_build_object('status','conflict',
        'error_code','S02_ROGUE_STROKE_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN v_existing.result||jsonb_build_object('status','duplicate','idempotent_replay',true);
  END IF;
  IF EXISTS (
    SELECT 1 FROM gm_s02.rogue_stroke_of_luck_decisions_2014
     WHERE room_id=v_room.id AND member_id=v_member AND receipt_id=p_receipt_id
  ) THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_ROGUE_STROKE_RECEIPT_ALREADY_DECIDED');
  END IF;

  SELECT * INTO v_receipt
    FROM gm_s02.receipts
   WHERE id=p_receipt_id AND room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_receipt.consumed_at IS NULL
     OR v_receipt.expires_at<=clock_timestamp() THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_ROGUE_STROKE_RECEIPT_INVALID');
  END IF;
  IF v_receipt.spell_cast_applied_at IS NOT NULL THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_ROGUE_STROKE_RECEIPT_ALREADY_APPLIED');
  END IF;

  SELECT * INTO v_permit FROM gm_s02.permits
   WHERE id=v_receipt.permit_id AND room_id=v_room.id AND member_id=v_member
   FOR SHARE;
  IF NOT FOUND OR v_permit.revoked_at IS NOT NULL
     OR v_permit.sheet_revision IS DISTINCT FROM v_binding.revision
     OR v_permit.turn_no IS DISTINCT FROM v_receipt.turn_no
     OR v_receipt.turn_no IS DISTINCT FROM v_room.turn_no THEN
    RETURN jsonb_build_object('status','conflict',
      'error_code','S02_ROGUE_STROKE_PERMIT_OR_TURN_CHANGED');
  END IF;

  SELECT * INTO v_request FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND member_id=v_member
     AND permit_id=v_permit.id
   FOR UPDATE;
  IF NOT FOUND OR v_request.rpc_result->>'receipt_id' IS DISTINCT FROM p_receipt_id::text THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_ROGUE_STROKE_ROLL_REQUEST_MISSING');
  END IF;

  -- Lock/check the once-per-rest resource before mutating either receipt.
  SELECT * INTO v_resource FROM gm_s02.class_feature_resources
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='rogue_stroke_of_luck'
   FOR UPDATE;
  IF NOT FOUND THEN
    INSERT INTO gm_s02.class_feature_resources(
      room_id,member_id,feature_key,maximum_uses,uses_remaining,
      reset_kind,source_revision
    ) VALUES (v_room.id,v_member,'rogue_stroke_of_luck',1,1,
      'short_or_long_rest',v_binding.revision)
    RETURNING * INTO v_resource;
  END IF;
  IF v_resource.source_revision IS DISTINCT FROM v_binding.revision
     OR v_resource.maximum_uses<>1
     OR v_resource.reset_kind<>'short_or_long_rest'
     OR v_resource.uses_remaining<1 THEN
    RETURN jsonb_build_object('status','rejected',
      'error_code','S02_ROGUE_STROKE_NO_USE_REMAINING');
  END IF;

  IF p_decision='ability_success' THEN
    -- Stroke of Luck applies to ability checks, never to saving throws or initiative.
    IF v_permit.is_saving_throw OR v_permit.skill IS NULL
       OR v_request.request_kind<>'check'
       OR v_request.rpc_result #>> '{result,save_kind}' IS DISTINCT FROM 'kontrol'
       OR coalesce(v_request.rpc_result #>> '{result,dc}','') !~ '^[1-9][0-9]?$'
       OR coalesce(v_request.rpc_result #>> '{result,total}','') !~ '^-?[0-9]+$'
       OR coalesce(v_request.rpc_result #>> '{result,modifier}','') !~ '^-?[0-9]+$' THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_ROGUE_STROKE_FAILED_ABILITY_CHECK_REQUIRED');
    END IF;
    v_dc:=(v_request.rpc_result #>> '{result,dc}')::integer;
    v_total:=(v_request.rpc_result #>> '{result,total}')::integer;
    IF v_total>=v_dc THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_ROGUE_STROKE_CHECK_NOT_FAILED');
    END IF;
    v_modifier:=(v_request.rpc_result #>> '{result,modifier}')::integer;
    v_natural:=coalesce(nullif(v_request.rpc_result #>> '{result,natural}','')::integer,0);
    v_new_result:=(v_request.rpc_result->'result')||jsonb_build_object(
      'rolled_natural',v_natural,
      'natural',20,
      'natural_20',true,
      'natural_1',false,
      'dice','[20]'::jsonb,
      'total',20+v_modifier,
      'success',true,
      'stroke_of_luck_applied',true,
      'stroke_of_luck_original_total',v_total,
      'stroke_of_luck_dc',v_dc
    );
    v_request_result:=jsonb_set(v_request.rpc_result,'{result}',v_new_result,true);
    UPDATE gm_s02.receipts SET result=v_new_result
     WHERE id=p_receipt_id AND room_id=v_room.id AND member_id=v_member;
    UPDATE gm_s02.roll_requests SET rpc_result=v_request_result
     WHERE room_id=v_room.id AND member_id=v_member
       AND gm_message_id=v_request.gm_message_id
       AND request_kind=v_request.request_kind AND marker_index=v_request.marker_index;
    v_message:=format('Şans Darbesi · %s kontrolü · D20 20 · %s · DC %s · BAŞARILI',
      v_permit.skill,20+v_modifier,v_dc);
    v_result:=jsonb_build_object(
      'status','used','feature','stroke_of_luck','decision','ability_success',
      'receipt_id',p_receipt_id,'skill',v_permit.skill,
      'rolled_natural',v_natural,'natural',20,'modifier',v_modifier,
      'total',20+v_modifier,'dc',v_dc,'success',true,
      'roll_result',v_new_result
    );
  ELSE
    -- Attack receipt mutation must happen before the service-only V5 apply owner.
    IF v_request.request_kind<>'attack'
       OR v_receipt.v5_combat_applied_at IS NOT NULL
       OR v_receipt.v5_combat_apply_result IS NOT NULL
       OR coalesce(v_receipt.result->>'roll_kind','')<>'weapon_attack'
       OR coalesce(v_receipt.result->>'hit','false')<>'false'
       OR v_request.rpc_result->'result' IS DISTINCT FROM v_receipt.result
       OR v_receipt.result->>'encounter_id' IS NULL
       OR v_receipt.result->>'target_actor_id' IS NULL THEN
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_ROGUE_STROKE_MISSED_WEAPON_ATTACK_REQUIRED');
    END IF;

    v_attack:=v_receipt.result;
    v_encounter_id:=(v_attack->>'encounter_id')::uuid;
    SELECT * INTO v_encounter FROM gm_combat.encounters
     WHERE room_id=v_room.id AND encounter_id=v_encounter_id AND status='active'
     FOR UPDATE;
    IF NOT FOUND OR v_encounter.initiative_state->>'current_actor_id' IS DISTINCT FROM v_member::text
       OR v_attack->>'encounter_revision' IS DISTINCT FROM v_encounter.revision::text THEN
      RETURN jsonb_build_object('status','conflict',
        'error_code','S02_ROGUE_STROKE_ATTACK_ENCOUNTER_CHANGED');
    END IF;
    SELECT * INTO v_turn FROM gm_combat.turn_economy
     WHERE room_id=v_room.id AND encounter_id=v_encounter_id
       AND actor_id=v_member::text
     FOR UPDATE;
    IF NOT FOUND OR v_turn.turn_id::text IS DISTINCT FROM v_attack->>'turn_id' THEN
      RETURN jsonb_build_object('status','conflict',
        'error_code','S02_ROGUE_STROKE_ATTACK_TURN_CHANGED');
    END IF;

    v_formula:=coalesce(v_attack->>'damage_dice_formula','');
    v_dice_match:=regexp_match(v_formula,'^([1-9][0-9]?)d(4|6|8|10|12|20)$');
    IF v_dice_match IS NOT NULL THEN
      v_dice_count:=v_dice_match[1]::integer;
      v_dice_sides:=v_dice_match[2]::integer;
      IF v_dice_count NOT BETWEEN 1 AND 10 THEN
        RETURN jsonb_build_object('status','rejected',
          'error_code','S02_ROGUE_STROKE_DAMAGE_DICE_LIMIT');
      END IF;
      FOR v_i IN 1..v_dice_count LOOP
        v_die:=1+floor(random()*v_dice_sides)::integer;
        v_damage_sum:=v_damage_sum+v_die;
        v_dice:=v_dice||jsonb_build_array(v_die);
      END LOOP;
    ELSIF v_formula IN ('1+STR','1+DEX') THEN
      v_damage_sum:=1;
    ELSE
      RETURN jsonb_build_object('status','rejected',
        'error_code','S02_ROGUE_STROKE_DAMAGE_FORMULA_UNSUPPORTED');
    END IF;
    v_damage_flat:=coalesce(nullif(v_attack->>'damage_flat_bonus','')::integer,0);
    v_damage_total:=greatest(0,v_damage_sum+v_damage_flat);

    -- Re-check Sneak Attack against the approved weapon, current turn and current
    -- target adjacency. A miss never receives automatic Sneak Attack from its old receipt.
    v_sneak_eligible:=false;
    v_sneak_applied:=false;
    IF coalesce(v_attack->>'sneak_attack_selected','true')='true'
       AND coalesce(v_attack->>'mode','normal')<>'disadvantage'
       AND NOT v_turn.sneak_attack_used THEN
      IF jsonb_typeof(v_binding.approved_sheet #> '{inventoryState,items}')='array' THEN
        SELECT item.value INTO v_weapon
          FROM jsonb_array_elements(v_binding.approved_sheet #> '{inventoryState,items}') item(value)
         WHERE coalesce(item.value->>'instanceId',item.value->>'instance_id')
             =v_attack->>'weapon_instance_id'
         LIMIT 1;
      END IF;
      v_properties:=coalesce(v_weapon #> '{snapshot,properties}','[]'::jsonb);
      v_finesse:=coalesce(v_properties @> '["F"]'::jsonb,false)
        OR lower(v_properties::text) LIKE '%finesse%';
      v_ranged:=coalesce(v_attack->>'melee_weapon_attack','true')='false'
        AND coalesce(v_attack->>'range_normal_ft','') ~ '^[1-9][0-9]*$';
      IF v_finesse OR v_ranged THEN
        v_sneak_eligible:=coalesce(v_attack->>'mode','normal')='advantage'
          OR gm_s02.rogue_sneak_attack_adjacent_enemy_2014(
            v_room.id,v_encounter_id,v_member::text,v_attack->>'target_actor_id'
          );
      END IF;
      IF v_sneak_eligible THEN
        v_sneak_count:=ceil(v_level::numeric/2)::integer;
        FOR v_i IN 1..v_sneak_count LOOP
          v_die:=1+floor(random()*6)::integer;
          v_sneak_sum:=v_sneak_sum+v_die;
          v_sneak_dice:=v_sneak_dice||jsonb_build_array(v_die);
        END LOOP;
        v_damage_total:=v_damage_total+v_sneak_sum;
        v_sneak_applied:=true;
      END IF;
    END IF;

    v_new_result:=v_attack||jsonb_build_object(
      'hit',true,
      'critical',false,
      'damage_dice',v_dice,
      'damage_dice_total',v_damage_sum,
      'damage_total',v_damage_total,
      'damage_applied',false,
      'stroke_of_luck_applied',true,
      'stroke_of_luck_decision','attack_hit',
      'stroke_of_luck_original_hit',false,
      'sneak_attack_eligible',v_sneak_eligible,
      'sneak_attack_applied',v_sneak_applied,
      'sneak_attack_deferred',false,
      'sneak_attack_dice',v_sneak_dice,
      'sneak_attack_dice_total',v_sneak_sum,
      'sneak_attack_dice_count',v_sneak_count,
      'sneak_attack_base_dice_count',v_sneak_count
    );
    v_request_result:=jsonb_set(v_request.rpc_result,'{result}',v_new_result,true);
    UPDATE gm_s02.receipts SET result=v_new_result
     WHERE id=p_receipt_id AND room_id=v_room.id AND member_id=v_member;
    UPDATE gm_s02.roll_requests SET rpc_result=v_request_result
     WHERE room_id=v_room.id AND member_id=v_member
       AND gm_message_id=v_request.gm_message_id
       AND request_kind=v_request.request_kind AND marker_index=v_request.marker_index;
    v_result:=jsonb_build_object(
      'status','used','feature','stroke_of_luck','decision','attack_hit',
      'receipt_id',p_receipt_id,'attack_result',v_new_result,
      'sneak_attack_applied',v_sneak_applied,
      'damage_total',v_damage_total,
      'encounter_id',v_encounter_id
    );
  END IF;

  -- Spend exactly one charge after the roll/attack result has been updated atomically.
  UPDATE gm_s02.class_feature_resources
     SET uses_remaining=0,updated_at=clock_timestamp()
   WHERE room_id=v_room.id AND member_id=v_member
     AND feature_key='rogue_stroke_of_luck'
   RETURNING uses_remaining INTO v_remaining;

  v_resource_json:=jsonb_build_object(
    'max',1,'current',v_remaining,'recharge','short_or_long_rest'
  );
  SELECT * INTO v_player FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_ROGUE_STROKE_PLAYER_SYNC_FAILED'; END IF;
  v_class_resources:=coalesce(v_player.character->'classResources','{}'::jsonb)
    ||jsonb_build_object('rogue.stroke_of_luck',v_resource_json);
  UPDATE public.dnd_players
     SET character=jsonb_set(coalesce(character,'{}'::jsonb),
       '{classResources}',v_class_resources,true)
   WHERE id=v_member AND room_id=v_room.id AND role='player';

  v_class_resources:=coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)
    ||jsonb_build_object('rogue.stroke_of_luck',v_resource_json);
  UPDATE gm_s02.bindings
     SET approved_sheet=jsonb_set(coalesce(approved_sheet,'{}'::jsonb),
       '{classResources}',v_class_resources,true)
   WHERE room_id=v_room.id AND member_id=v_member
     AND user_id=v_user AND approved_revision=revision;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_ROGUE_STROKE_APPROVED_SHEET_SYNC_FAILED'; END IF;

  IF v_encounter_id IS NOT NULL THEN
    UPDATE gm_combat.combatant_states
       SET sheet_snapshot=jsonb_set(coalesce(sheet_snapshot,'{}'::jsonb),
             '{classResources}',v_class_resources,true),
           resource_snapshot=coalesce(resource_snapshot,'{}'::jsonb)
             ||jsonb_build_object('rogue_stroke_of_luck',v_resource_json),
           state_revision=state_revision+1,updated_at=clock_timestamp()
     WHERE room_id=v_room.id AND encounter_id=v_encounter_id
       AND actor_id=v_member::text;
  END IF;

  INSERT INTO gm_s02.rogue_stroke_of_luck_decisions_2014(
    room_id,member_id,request_id,receipt_id,request_digest,result
  ) VALUES(v_room.id,v_member,p_request_id,p_receipt_id,v_digest,
    v_result||jsonb_build_object('uses_remaining',v_remaining));

  v_message:=CASE WHEN p_decision='attack_hit'
    THEN 'Şans Darbesi · Iska isabete dönüştürüldü; hasar zarları yeniden atıldı.'
    ELSE 'Şans Darbesi · Başarısız yetenek kontrolü 20 olarak kabul edildi.'
  END;
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message,'party');

  RETURN v_result||jsonb_build_object(
    'uses_remaining',v_remaining,
    'reset_kind','short_or_long_rest',
    'idempotent_replay',false
  );
END;
$fn$;

ALTER FUNCTION public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text)
  FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text)
  TO authenticated;

-- Restore Stroke of Luck on both short and long rests in the existing class-rest owner.
DO $patch_rogue_stroke_rest_2014$
DECLARE
  v_definition text;
  v_anchor text:='  IF v_class IN (''bard'',''ozan'') THEN';
  v_patch text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.s02_apply_class_feature_rest_v1(text,text,text)'::regprocedure
  );
  IF position('rogue.stroke_of_luck' IN v_definition)>0 THEN
    RETURN;
  END IF;
  v_patch:=$patch$
  IF v_class IN ('rogue','duzenbaz') AND v_level=20
     AND v_request_data->>'kind' IN ('short','long') THEN
    INSERT INTO gm_s02.class_feature_resources(
      room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,
      source_revision,last_rest_request_id
    ) VALUES(v_room.id,v_member,'rogue_stroke_of_luck',1,1,
      'short_or_long_rest',v_binding.revision,p_request_id)
    ON CONFLICT(room_id,member_id,feature_key) DO UPDATE
      SET maximum_uses=1,uses_remaining=1,reset_kind='short_or_long_rest',
          source_revision=EXCLUDED.source_revision,
          last_rest_request_id=EXCLUDED.last_rest_request_id,
          updated_at=clock_timestamp()
      WHERE gm_s02.class_feature_resources.last_rest_request_id
            IS DISTINCT FROM EXCLUDED.last_rest_request_id;

    UPDATE public.dnd_players player
       SET character=jsonb_set(
         coalesce(player.character,'{}'::jsonb),'{classResources}',
         coalesce(player.character->'classResources','{}'::jsonb)
           ||jsonb_build_object('rogue.stroke_of_luck',
             jsonb_build_object('max',1,'current',1,'recharge','short_or_long_rest')),
         true
       )
     WHERE player.id=v_member AND player.room_id=v_room.id AND player.role='player';

    UPDATE gm_s02.bindings
       SET approved_sheet=jsonb_set(
         coalesce(approved_sheet,'{}'::jsonb),'{classResources}',
         coalesce(approved_sheet->'classResources','{}'::jsonb)
           ||jsonb_build_object('rogue.stroke_of_luck',
             jsonb_build_object('max',1,'current',1,'recharge','short_or_long_rest')),
         true
       )
     WHERE room_id=v_room.id AND member_id=v_member
       AND user_id=v_user AND approved_revision=revision;

    RETURN v_rest_result||jsonb_build_object(
      'feature_key','rogue_stroke_of_luck','maximum_uses',1,
      'uses_remaining',1,'reset_kind','short_or_long_rest'
    );
  END IF;

$patch$;
  IF position(v_anchor IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_REST_OWNER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_anchor,v_patch||v_anchor);
  EXECUTE v_definition;
END;
$patch_rogue_stroke_rest_2014$;

NOTIFY pgrst,'reload schema';
COMMIT;
