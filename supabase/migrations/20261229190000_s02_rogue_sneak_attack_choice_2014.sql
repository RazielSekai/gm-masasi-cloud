-- D&D 5e 2014 Rogue Sneak Attack: player may defer the once-per-turn use.
-- The client expresses intent only; S-02 derives eligibility and damage dice,
-- while Combat Owner continues to atomically consume the turn marker.
BEGIN;

DO $patch$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL THEN
    RAISE EXCEPTION 'S02_ROGUE_SNEAK_CHOICE_BASE_ATTACK_RPC_MISSING';
  END IF;

  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  v_old:=E'  v_sneak_attack_dice jsonb:=''[]''::jsonb;';
  v_new:=v_old||E'\n  v_sneak_attack_use boolean := current_setting(''gm_s02.use_sneak_attack'',true) IS DISTINCT FROM ''false'';';
  IF length(v_definition)-length(replace(v_definition,v_old,''))<>length(v_old) THEN
    RAISE EXCEPTION 'S02_ROGUE_SNEAK_CHOICE_USE_DECLARATION_ANCHOR_INVALID';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF v_sneak_attack_eligible THEN';
  v_new:=E'  IF v_sneak_attack_eligible AND v_sneak_attack_use THEN';
  IF length(v_definition)-length(replace(v_definition,v_old,''))<>length(v_old) THEN
    RAISE EXCEPTION 'S02_ROGUE_SNEAK_CHOICE_APPLY_ANCHOR_INVALID';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      ''sneak_attack_eligible'',v_sneak_attack_eligible,';
  v_new:=v_old||E'\n      ''sneak_attack_selected'',v_sneak_attack_use,\n      ''sneak_attack_deferred'',v_sneak_attack_eligible AND NOT v_sneak_attack_use,';
  IF length(v_definition)-length(replace(v_definition,v_old,''))<>length(v_old) THEN
    RAISE EXCEPTION 'S02_ROGUE_SNEAK_CHOICE_RECEIPT_ANCHOR_INVALID';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch$;

-- Keep the original v1 RPC unchanged at the API boundary for older clients.
-- The v2 wrapper scopes the player's opt-in to this one RPC call and restores
-- any prior setting even when the inner attack roll raises an exception.
CREATE OR REPLACE FUNCTION public.s02_roll_gm_weapon_attack_v2(
  p_code text,
  p_invite text,
  p_marker_index integer DEFAULT NULL,
  p_use_sneak_attack boolean DEFAULT true
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path TO 'pg_catalog','public'
AS $function$
DECLARE
  v_previous_setting text;
  v_result jsonb;
BEGIN
  IF p_use_sneak_attack IS NULL THEN
    RAISE EXCEPTION 'S02_SNEAK_ATTACK_CHOICE_REQUIRED';
  END IF;

  v_previous_setting:=current_setting('gm_s02.use_sneak_attack',true);
  PERFORM set_config('gm_s02.use_sneak_attack',p_use_sneak_attack::text,true);
  BEGIN
    v_result:=public.s02_roll_gm_weapon_attack_v1(p_code,p_invite,p_marker_index);
  EXCEPTION WHEN OTHERS THEN
    PERFORM set_config('gm_s02.use_sneak_attack',coalesce(v_previous_setting,''),true);
    RAISE;
  END;
  PERFORM set_config('gm_s02.use_sneak_attack',coalesce(v_previous_setting,''),true);
  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.s02_roll_gm_weapon_attack_v2(text,text,integer,boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_roll_gm_weapon_attack_v2(text,text,integer,boolean)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_weapon_attack_v2(text,text,integer,boolean)
  TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;
