-- D&D 5e 2014: Restrained reduces speed to 0 and therefore blocks Dash movement gain.
-- The original Step of the Wind migration is already recorded in some production installs;
-- this forward-only patch safely corrects existing deployments and is idempotent for clean installs.
BEGIN;

DO $step_of_the_wind_restrained_speed$
DECLARE
  v_definition text;
  v_old text:='IN (''grappled'')';
  v_new text:='IN (''grappled'',''restrained'')';
BEGIN
  IF to_regprocedure('public.s02_monk_step_of_the_wind_v1(text,text,uuid,bigint,bigint,text)') IS NULL THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_RPC_MISSING';
  END IF;

  SELECT pg_get_functiondef(
    'public.s02_monk_step_of_the_wind_v1(text,text,uuid,bigint,bigint,text)'::regprocedure
  ) INTO v_definition;

  IF position(v_new IN v_definition)>0 THEN
    -- Already corrected by a newer base migration; keep this patch safe to rerun.
    NULL;
  ELSIF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_RESTRAINED_PATCH_ANCHOR_MISSING';
  ELSE
    EXECUTE replace(v_definition,v_old,v_new);
  END IF;

  SELECT pg_get_functiondef(
    'public.s02_monk_step_of_the_wind_v1(text,text,uuid,bigint,bigint,text)'::regprocedure
  ) INTO v_definition;
  IF position(v_new IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_MONK_STEP_WIND_RESTRAINED_PATCH_VERIFY_FAILED';
  END IF;
END;
$step_of_the_wind_restrained_speed$;

COMMIT;
