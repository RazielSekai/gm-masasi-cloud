-- Restore D&D 5e 2014 Dodge advantage on spell Dexterity saving throws
-- after the later S-02 spell-save damage receipt owner has replaced that function.
-- This migration intentionally runs after 20261230171000_v5_s02_spell_save_damage_receipt_v1.sql.
BEGIN;

DO $rebind_dodge_spell_save$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_roll_gm_spell_save_v1(text,text,integer)'::regprocedure
  ),E'\\r','');

  -- Idempotent re-application: do not inject the Dodge branch twice.
  IF position('v_target.dodge_active' IN v_definition)>0
     AND position('v_advantage:=true' IN replace(v_definition,' ',''))>0 THEN
    RETURN;
  END IF;

  -- Preserve the existing 2014 advantage/disadvantage cancellation after
  -- adding Dodge's advantage for a conscious, mobile target's DEX save only.
  v_old:=E'  IF v_advantage AND v_disadvantage THEN v_advantage:=false; v_disadvantage:=false; END IF;\n';
  v_new:=E'  IF v_save_ability=''dex'' AND v_target.dodge_active\n'
    ||E'     AND v_target.hit_points>0 AND v_target.movement_speed_ft>0\n'
    ||E'     AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,''[]''::jsonb)) c(value)\n'
    ||E'       WHERE lower(coalesce(c.value->>''condition_id'',c.value->>''conditionId'',c.value #>> ''{}''))\n'
    ||E'         IN (''incapacitated'',''unconscious'',''paralyzed'',''petrified'',''stunned'')) THEN\n'
    ||E'    v_advantage:=true;\n'
    ||E'  END IF;\n'
    ||v_old;

  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_DODGE_SPELL_SAVE_REBIND_ANCHOR_MISSING';
  END IF;

  EXECUTE replace(v_definition,v_old,v_new);

  v_definition:=replace(pg_get_functiondef(
    'public.s02_roll_gm_spell_save_v1(text,text,integer)'::regprocedure
  ),E'\\r','');
  IF position('v_target.dodge_active' IN v_definition)=0
     OR position('v_save_ability=''dex''' IN v_definition)=0
     OR position('v_advantage:=true' IN replace(v_definition,' ',''))=0 THEN
    RAISE EXCEPTION 'S02_DODGE_SPELL_SAVE_REBIND_VERIFICATION_FAILED';
  END IF;
END;
$rebind_dodge_spell_save$;

COMMIT;
