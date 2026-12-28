-- Expose the server-owned active-scene NPC roster to the narrative orchestrator.
-- The GM-memory in_scene flag is descriptive legacy state and may be stale;
-- narrative_session_state.active_scene_npc_ids is the canonical V4/NE projection.
BEGIN;

DO $patch$
DECLARE
  v_proc oid := to_regprocedure('public.dnd_get_narrative_context_read_v1(text,text,text[])');
  v_definition text;
  v_needle text := $needle$'active_hooks',coalesce(v_session.active_hooks,'[]'::jsonb),'last_resolved_hooks',coalesce(v_session.last_resolved_hooks,'[]'::jsonb),'resolved_hooks',coalesce(v_session.resolved_hooks,'[]'::jsonb)$needle$;
  v_replacement text := $replacement$'active_hooks',coalesce(v_session.active_hooks,'[]'::jsonb),'stored_active_scene_npc_ids',coalesce(v_session.active_scene_npc_ids,'[]'::jsonb),'last_resolved_hooks',coalesce(v_session.last_resolved_hooks,'[]'::jsonb),'resolved_hooks',coalesce(v_session.resolved_hooks,'[]'::jsonb)$replacement$;
BEGIN
  IF v_proc IS NULL THEN
    RAISE EXCEPTION 'NARRATIVE_SCENE_ROSTER_READ_RPC_MISSING';
  END IF;

  SELECT pg_get_functiondef(v_proc) INTO v_definition;
  IF position(v_replacement IN v_definition)=0 THEN
    IF position(v_needle IN v_definition)=0 THEN
      RAISE EXCEPTION 'NARRATIVE_SCENE_ROSTER_READ_PATCH_POINT_NOT_FOUND';
    END IF;
    v_definition:=replace(v_definition,v_needle,v_replacement);
    EXECUTE v_definition;
  END IF;
END;
$patch$;

NOTIFY pgrst, 'reload schema';
COMMIT;
