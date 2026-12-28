-- Safe campaign directory for authenticated GM administration.
-- Returns compact campaign metadata only; full manifests remain service-role-only.
BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('gm_adventure.campaign_manifests') IS NULL
     OR to_regprocedure('auth.role()') IS NULL THEN
    RAISE EXCEPTION 'ADVENTURE_CAMPAIGN_DIRECTORY_REQUIRES_MANIFEST_REGISTRY';
  END IF;
END;
$preflight$;

CREATE OR REPLACE FUNCTION public.gm_adventure_list_campaigns_v1()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_campaigns jsonb;
BEGIN
  IF coalesce(auth.role(),'') IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'GM_ADVENTURE_SERVICE_ROLE_REQUIRED';
  END IF;

  SELECT coalesce(
    pg_catalog.jsonb_agg(
      pg_catalog.jsonb_build_object(
        'campaign_id', item.campaign_id,
        'campaign_version', item.campaign_version,
        'title', item.title,
        'world_package_id', item.world_package_id,
        'world_package_version', item.world_package_version,
        'start_adventure_id', item.start_adventure_id,
        'registered_at', item.registered_at
      )
      ORDER BY item.registered_at DESC, item.campaign_id, item.campaign_version
    ),
    '[]'::jsonb
  )
    INTO v_campaigns
    FROM (
      SELECT
        c.campaign_id,
        c.campaign_version,
        c.manifest_payload->>'title' AS title,
        c.manifest_payload->'world'->>'package_id' AS world_package_id,
        c.manifest_payload->'world'->>'package_version' AS world_package_version,
        c.manifest_payload->>'start_adventure_id' AS start_adventure_id,
        c.registered_at
      FROM gm_adventure.campaign_manifests c
      ORDER BY c.registered_at DESC, c.campaign_id, c.campaign_version
      LIMIT 100
    ) item;

  RETURN pg_catalog.jsonb_build_object(
    'status','found',
    'campaigns',v_campaigns
  );
END;
$function$;
ALTER FUNCTION public.gm_adventure_list_campaigns_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_adventure_list_campaigns_v1() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_adventure_list_campaigns_v1() TO service_role;

NOTIFY pgrst, 'reload schema';
COMMIT;
