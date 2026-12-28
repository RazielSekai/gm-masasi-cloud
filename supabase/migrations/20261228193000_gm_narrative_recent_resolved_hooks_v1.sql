-- Keep a bounded per-turn resolution snapshot separate from the cumulative hook archive.
-- The narrator uses this one-turn snapshot to avoid immediately reopening resolved topics.
-- Existing resolved_hooks remains historical and is intentionally not backfilled.
BEGIN;

ALTER TABLE public.narrative_session_state
  ADD COLUMN IF NOT EXISTS last_resolved_hooks jsonb NOT NULL DEFAULT '[]'::jsonb;

DO $constraint$
BEGIN
  IF NOT EXISTS (
    SELECT 1
      FROM pg_constraint
     WHERE conrelid = 'public.narrative_session_state'::regclass
       AND conname = 'narrative_session_state_last_resolved_hooks_array'
  ) THEN
    ALTER TABLE public.narrative_session_state
      ADD CONSTRAINT narrative_session_state_last_resolved_hooks_array
      CHECK (jsonb_typeof(last_resolved_hooks) = 'array');
  END IF;
END;
$constraint$;

-- The canonical writer already validates NE V2 resolved_hooks as <=2 strings,
-- then stores the cumulative union in resolved_hooks. Add a separate assignment
-- from the current accepted NE payload; leave the historical union untouched.
DO $writer$
DECLARE
  v_definition text;
  v_needle text := $needle$           active_hooks=v_ne->'active_hooks',$needle$;
  v_replacement text := $replacement$           active_hooks=v_ne->'active_hooks',
           last_resolved_hooks=v_ne->'resolved_hooks',$replacement$;
  v_proc regprocedure := to_regprocedure('public.dnd_apply_gm_update_v4(text,text,text,jsonb,text)');
BEGIN
  IF v_proc IS NULL THEN
    RAISE EXCEPTION 'RECENT_RESOLVED_HOOKS_WRITER_NOT_FOUND';
  END IF;

  v_definition := pg_get_functiondef(v_proc);
  IF position(v_replacement IN v_definition) = 0 THEN
    IF position(v_needle IN v_definition) = 0 THEN
      RAISE EXCEPTION 'RECENT_RESOLVED_HOOKS_WRITER_PATCH_POINT_NOT_FOUND';
    END IF;
    v_definition := replace(v_definition, v_needle, v_replacement);
    EXECUTE v_definition;
  END IF;
END;
$writer$;

-- Preserve the read-only GM Context contract and expose the per-turn snapshot.
DO $reader$
DECLARE
  v_definition text;
  v_needle text := $needle$      'active_hooks',coalesce(v_session.active_hooks,'[]'::jsonb),'resolved_hooks',coalesce(v_session.resolved_hooks,'[]'::jsonb)),$needle$;
  v_replacement text := $replacement$      'active_hooks',coalesce(v_session.active_hooks,'[]'::jsonb),'last_resolved_hooks',coalesce(v_session.last_resolved_hooks,'[]'::jsonb),'resolved_hooks',coalesce(v_session.resolved_hooks,'[]'::jsonb)),$replacement$;
  v_proc regprocedure := to_regprocedure('public.dnd_get_narrative_context_read_v1(text,text,text[])');
BEGIN
  IF v_proc IS NULL THEN
    RAISE EXCEPTION 'RECENT_RESOLVED_HOOKS_READ_RPC_NOT_FOUND';
  END IF;

  v_definition := pg_get_functiondef(v_proc);
  IF position(v_replacement IN v_definition) = 0 THEN
    IF position(v_needle IN v_definition) = 0 THEN
      RAISE EXCEPTION 'RECENT_RESOLVED_HOOKS_READ_RPC_PATCH_POINT_NOT_FOUND';
    END IF;
    v_definition := replace(v_definition, v_needle, v_replacement);
    EXECUTE v_definition;
  END IF;
END;
$reader$;

COMMENT ON COLUMN public.narrative_session_state.last_resolved_hooks IS
  'Resolved hook list from the most recently accepted NE V2 turn; distinct from the cumulative resolved_hooks archive.';

NOTIFY pgrst, 'reload schema';
COMMIT;
