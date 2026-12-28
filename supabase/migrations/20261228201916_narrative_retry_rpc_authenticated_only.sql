-- The A16.35 S-02 client establishes an anonymous Supabase Auth session
-- before invoking this RPC. Anonymous Auth users execute as the authenticated
-- database role, so the unauthenticated anon role does not need EXECUTE access.
-- Keep the room-code + GM-key check inside the SECURITY DEFINER function.

BEGIN;

REVOKE ALL
  ON FUNCTION public.dnd_apply_gm_update_v4_narrative_retry_v1(text,text,uuid,text,jsonb)
  FROM PUBLIC, anon;

GRANT EXECUTE
  ON FUNCTION public.dnd_apply_gm_update_v4_narrative_retry_v1(text,text,uuid,text,jsonb)
  TO authenticated;

COMMENT ON FUNCTION public.dnd_apply_gm_update_v4_narrative_retry_v1(text,text,uuid,text,jsonb)
  IS 'GM-only narrative retry. Execute is limited to authenticated Supabase sessions; the A16.35 S-02 client obtains an anonymous Auth session before RPC calls (anonymous Auth users use the authenticated database role). Room code + GM key are still validated in-function.';

COMMIT;
