-- V5 D&D 5e 2014 death-save and concentration binding acceptance.
-- Runs after the disposable V4 + S-02 + V5 fixture and death2014 schema are installed.
BEGIN;
DO $v5_death_concentration$
DECLARE
  v_state jsonb;
  v_result jsonb;
  v_guard text;
  v_damage_owner text;
  v_attack_owner text;
  v_concentration text;
  v_trigger_count integer;
BEGIN
  IF to_regprocedure('gm_death2014.apply_v5(uuid,uuid,uuid,jsonb,text)') IS NULL
     OR to_regprocedure('gm_death2014.sync_v5_projection(uuid,uuid,uuid)') IS NULL
     OR to_regprocedure('public.death2014_v5_current_turn_result(text)') IS NULL
     OR to_regprocedure('gm_combat.has_constitution_save_proficiency_2014(jsonb)') IS NULL
     OR to_regprocedure('gm_combat.constitution_save_bonus_2014(jsonb)') IS NULL THEN
    RAISE EXCEPTION 'V5_DEATH_CONCENTRATION_FUNCTIONS_MISSING';
  END IF;

  -- Kanguen 1.44.0 2014 class names: Barbar, Savaşçı, Sorcerer Aslı, Wizard/Büyücü.
  IF NOT gm_combat.has_constitution_save_proficiency_2014('{"class":"Barbar"}'::jsonb)
     OR NOT gm_combat.has_constitution_save_proficiency_2014('{"class":"Savaşçı"}'::jsonb)
     OR NOT gm_combat.has_constitution_save_proficiency_2014('{"class":"Büyücü Aslı"}'::jsonb)
     OR NOT gm_combat.has_constitution_save_proficiency_2014(
       '{"class":"Wizard","classProgressionV1":{"sheet":{"savingThrowProficiencies":["constitution"]}}}'::jsonb
     )
     OR gm_combat.has_constitution_save_proficiency_2014('{"class":"Büyücü"}'::jsonb)
     OR NOT gm_combat.has_constitution_save_proficiency_2014(
       '{"class":"Barbar","classProgressionV1":{"sheet":{"savingThrowProficiencies":[]}}}'::jsonb
     ) THEN
    RAISE EXCEPTION 'V5_CONSTITUTION_SAVE_PROFICIENCY_CLASS_MAPPING_INVALID';
  END IF;

  IF gm_combat.constitution_save_bonus_2014('{"savingThrowBonuses":{"con":2}}'::jsonb)<>2
     OR gm_combat.constitution_save_bonus_2014(
       '{"savingThrowBonuses":[{"ability":"constitution","bonus":3}]}'::jsonb
     )<>3 THEN
    RAISE EXCEPTION 'V5_CONSTITUTION_SAVE_BONUS_INVALID';
  END IF;

  -- D&D 5e 2014: a critical hit against a dying creature causes two failures;
  -- a natural 20 on the death save restores 1 HP and returns the creature to active.
  v_state:='{"hp":0,"maxHp":12,"tempHp":0,"status":"dying","successes":0,"failures":0,"reviveAt":null}'::jsonb;
  v_result:=gm_death2014.reduce(v_state,
    '{"kind":"damage","amount":1,"critical":true,"now":0,"delay_hours":1}'::jsonb);
  IF (v_result->>'failures')::integer<>2 OR v_result->>'status'<>'dying' THEN
    RAISE EXCEPTION 'V5_DEATH_CRITICAL_TWO_FAILURES_INVALID';
  END IF;
  v_result:=gm_death2014.reduce(v_state,
    '{"kind":"death_save","die":20,"now":0,"delay_hours":1}'::jsonb);
  IF (v_result->>'hp')::integer<>1 OR v_result->>'status'<>'active' THEN
    RAISE EXCEPTION 'V5_DEATH_NATURAL_TWENTY_RECOVERY_INVALID';
  END IF;

  v_guard:=pg_get_functiondef('gm_death2014.guard_hp()'::regprocedure);
  IF position('gm_combat.hp_write_authorized' in v_guard)=0 THEN
    RAISE EXCEPTION 'V5_DEATH_HP_GUARD_DOES_NOT_ACCEPT_TRUSTED_COMBAT_OWNER';
  END IF;
  v_damage_owner:=pg_get_functiondef(
    'public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
  );
  IF position('critical' in lower(v_damage_owner))=0
     OR position('gm-death2014' in v_damage_owner)=0 THEN
    RAISE EXCEPTION 'V5_DAMAGE_OWNER_DEATH_BRIDGE_FIELDS_MISSING';
  END IF;
  v_attack_owner:=pg_get_functiondef(
    'public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure
  );
  IF position('critical' in lower(v_attack_owner))=0 THEN
    RAISE EXCEPTION 'V5_ATTACK_CRITICAL_FLAG_NOT_FORWARDED';
  END IF;

  v_concentration:=pg_get_functiondef(
    'public.s02_roll_concentration_save_v1(text,text,uuid)'::regprocedure
  );
  IF position('has_constitution_save_proficiency_2014' in v_concentration)=0
     OR position('constitution_save_bonus_2014' in v_concentration)=0 THEN
    RAISE EXCEPTION 'V5_CONCENTRATION_ROLLER_NOT_USING_2014_CLASS_AND_BONUS_HELPERS';
  END IF;
  IF NOT has_function_privilege('authenticated',
      'public.s02_roll_concentration_save_v1(text,text,uuid)','EXECUTE')
     OR NOT has_function_privilege('authenticated',
      'public.s02_get_pending_concentration_saves_v1(text,text)','EXECUTE') THEN
    RAISE EXCEPTION 'V5_CONCENTRATION_PLAYER_RPC_GRANTS_MISSING';
  END IF;
  IF has_function_privilege('authenticated',
      'gm_combat.has_constitution_save_proficiency_2014(jsonb)','EXECUTE')
     OR has_function_privilege('anon',
      'gm_death2014.apply_v5(uuid,uuid,uuid,jsonb,text)','EXECUTE') THEN
    RAISE EXCEPTION 'V5_DEATH_CONCENTRATION_INTERNAL_FUNCTION_EXPOSED';
  END IF;

  SELECT count(*) INTO v_trigger_count
  FROM pg_trigger
  WHERE tgrelid='gm_combat.domain_events'::regclass
    AND tgname='domain_event_v5_death_bridge_2014'
    AND NOT tgisinternal;
  IF v_trigger_count<>1 THEN
    RAISE EXCEPTION 'V5_DEATH_DOMAIN_EVENT_BRIDGE_TRIGGER_MISSING';
  END IF;
  IF NOT has_function_privilege('authenticated',
      'public.death2014_v5_current_turn_result(text)','EXECUTE') THEN
    RAISE EXCEPTION 'V5_DEATH_CURRENT_TURN_RESULT_NOT_PLAYER_READABLE';
  END IF;
END
$v5_death_concentration$;
ROLLBACK;
