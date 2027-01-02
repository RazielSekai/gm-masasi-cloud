-- D&D 5e 2014 Rogue Stroke of Luck receipt and one-use resource acceptance.
BEGIN;
DO $rogue_stroke_of_luck$
DECLARE
  v_room uuid:='16000000-0000-4000-8000-000000000001';
  v_member uuid:='16400000-0000-4000-8000-000000000002';
  v_user uuid:='71000000-0000-4000-8000-000000000002';
  v_encounter gm_combat.encounters%ROWTYPE;
  v_sheet jsonb;
  v_rev bigint;
  v_attack_receipt uuid:=gen_random_uuid();
  v_skill_receipt uuid:=gen_random_uuid();
  v_hit_receipt uuid:=gen_random_uuid();
  v_apply jsonb;
  v_duplicate jsonb;
  v_remaining integer;
BEGIN
  IF to_regprocedure('public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text)') IS NULL THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_RPC_MISSING';
  END IF;
  IF NOT has_function_privilege('authenticated',
       'public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text)','EXECUTE')
     OR has_function_privilege('anon',
       'public.s02_rogue_stroke_of_luck_2014(text,text,uuid,uuid,text)','EXECUTE')
     OR has_table_privilege('authenticated','gm_s02.class_feature_resources','SELECT') THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_ACL_INVALID';
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=v_room AND status='active'
   ORDER BY updated_at DESC,created_at DESC,encounter_id LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_ENCOUNTER_FIXTURE_MISSING'; END IF;
  SELECT user_id,approved_sheet,revision INTO v_user,v_sheet,v_rev
    FROM gm_s02.bindings WHERE room_id=v_room AND member_id=v_member;
  IF v_sheet IS NULL THEN RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_BINDING_FIXTURE_MISSING'; END IF;
  v_sheet:=v_sheet||jsonb_build_object('class','Rogue','level',20);
  UPDATE gm_s02.bindings SET approved_sheet=v_sheet,revision=revision+1,approved_revision=revision+1
   WHERE room_id=v_room AND member_id=v_member RETURNING revision INTO v_rev;
  UPDATE public.dnd_players SET character=v_sheet WHERE id=v_member AND room_id=v_room;
  INSERT INTO gm_s02.receipts(
    id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at,consumed_at
  ) VALUES
    (v_attack_receipt,gen_random_uuid(),v_room,v_member,gen_random_uuid(),10,
      jsonb_build_object('roll_kind','weapon_attack','hit',false,'natural_1',false,
        'target_actor_id','npc:stroke-target','encounter_id',v_encounter.encounter_id,
        'damage_total',0),now()+interval '1 year',now()),
    (v_skill_receipt,gen_random_uuid(),v_room,v_member,gen_random_uuid(),10,
      jsonb_build_object('roll_kind','ability_check','skill','stealth','success',false,
        'natural',4,'total',9,'encounter_id',v_encounter.encounter_id),now()+interval '1 year',now()),
    (v_hit_receipt,gen_random_uuid(),v_room,v_member,gen_random_uuid(),10,
      jsonb_build_object('roll_kind','weapon_attack','hit',true,'natural_1',false,
        'target_actor_id','npc:stroke-target','encounter_id',v_encounter.encounter_id),now()+interval '1 year',now())
  ON CONFLICT(id) DO NOTHING;

  PERFORM set_config('request.jwt.claim.role','authenticated',true);
  PERFORM set_config('request.jwt.claim.sub',v_user::text,true);
  v_apply:=public.s02_rogue_stroke_of_luck_2014(
    'GME2E16','fixture-invite-16',gen_random_uuid(),v_attack_receipt,'attack_hit'
  );
  IF v_apply->>'status'<>'used'
     OR v_apply->'result'->>'hit'<>'true'
     OR v_apply->'result'->>'stroke_of_luck_applied'<>'true'
     OR (v_apply->>'uses_remaining')::integer<>0 THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_MISSED_ATTACK_NOT_CONVERTED: %',v_apply;
  END IF;

  v_apply:=public.s02_rogue_stroke_of_luck_2014(
    'GME2E16','fixture-invite-16',gen_random_uuid(),v_skill_receipt,'ability_success'
  );
  IF v_apply->>'status'<>'rejected'
     OR v_apply->>'error_code'<>'S02_ROGUE_STROKE_OF_LUCK_NO_USES_REMAINING' THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_MORE_THAN_ONE_USE_PER_LONG_REST: %',v_apply;
  END IF;

  v_apply:=public.s02_rogue_stroke_of_luck_2014(
    'GME2E16','fixture-invite-16',gen_random_uuid(),v_hit_receipt,'attack_hit'
  );
  IF v_apply->>'status'<>'rejected'
     OR v_apply->>'error_code'<>'S02_ROGUE_STROKE_OF_LUCK_REQUIRES_MISSED_WEAPON_ATTACK' THEN
    RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_CHANGED_A_HIT: %',v_apply;
  END IF;

  SELECT uses_remaining INTO v_remaining FROM gm_s02.class_feature_resources
   WHERE room_id=v_room AND member_id=v_member AND feature_key='rogue_stroke_of_luck';
  IF v_remaining<>0 THEN RAISE EXCEPTION 'S02_ROGUE_STROKE_OF_LUCK_RESOURCE_NOT_SPENT_ONCE'; END IF;

  RAISE NOTICE 'PASS: Stroke of Luck converts a recorded missed weapon attack to a hit, refuses an already-hit attack, and only one use is available until long rest.';
END;
$rogue_stroke_of_luck$;
ROLLBACK;
