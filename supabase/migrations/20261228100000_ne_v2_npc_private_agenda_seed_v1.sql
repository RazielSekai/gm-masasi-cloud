-- Atomically seed a first GM-private NPC agenda alongside the normal V4 + NE write.
-- Existing manually-authored agendas are immutable to automatic generation.
BEGIN;

CREATE OR REPLACE FUNCTION public.dnd_apply_gm_update_v4_with_npc_agendas(
  p_room_code text,
  p_gm_key text,
  p_reply text,
  p_update jsonb,
  p_world_state text DEFAULT NULL,
  p_private_agenda_seeds jsonb DEFAULT '[]'::jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public','pg_temp'
AS $function$
DECLARE
  v_result jsonb;
  v_room_id uuid;
  v_item jsonb;
  v_npc_id text;
  v_agenda text;
  v_seen text[] := ARRAY[]::text[];
  v_seeded integer := 0;
  v_rows integer := 0;
BEGIN
  IF p_private_agenda_seeds IS NULL THEN p_private_agenda_seeds := '[]'::jsonb; END IF;
  IF jsonb_typeof(p_private_agenda_seeds) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_private_agenda_seeds) > 8 THEN
    RAISE EXCEPTION USING ERRCODE='PZ001', MESSAGE='NPC_PRIVATE_AGENDA_SEEDS_INVALID';
  END IF;

  -- Validate the complete seed list before calling the durable V4 writer.
  FOR v_item IN SELECT value FROM jsonb_array_elements(p_private_agenda_seeds)
  LOOP
    IF jsonb_typeof(v_item) IS DISTINCT FROM 'object'
       OR NOT public.dnd_json_object_keys_allowed_a1632(v_item,ARRAY['npc_id','private_agenda'])
       OR NOT (v_item ?& ARRAY['npc_id','private_agenda'])
       OR jsonb_typeof(v_item->'npc_id') IS DISTINCT FROM 'string'
       OR jsonb_typeof(v_item->'private_agenda') IS DISTINCT FROM 'string' THEN
      RAISE EXCEPTION USING ERRCODE='PZ001', MESSAGE='NPC_PRIVATE_AGENDA_SEED_INVALID';
    END IF;
    v_npc_id := btrim(v_item->>'npc_id');
    v_agenda := btrim(v_item->>'private_agenda');
    IF v_npc_id !~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$'
       OR char_length(v_agenda) < 24
       OR char_length(v_agenda) > 1200
       OR v_npc_id = ANY(v_seen) THEN
      RAISE EXCEPTION USING ERRCODE='PZ001', MESSAGE='NPC_PRIVATE_AGENDA_SEED_INVALID';
    END IF;
    IF NOT (
      coalesce(p_update #> '{ne,active_scene_npc_ids}','[]'::jsonb) ? v_npc_id
      OR EXISTS (
        SELECT 1
          FROM jsonb_array_elements(
            CASE WHEN jsonb_typeof(p_update #> '{memory,npcs}')='array'
                 THEN p_update #> '{memory,npcs}' ELSE '[]'::jsonb END
          ) AS n(value)
         WHERE coalesce(n.value->>'key',
                        CASE WHEN n.value->>'id' LIKE 'npc:%' THEN n.value->>'id' END,
                        CASE WHEN n.value->>'npc_id' LIKE 'npc:%' THEN n.value->>'npc_id' END) = v_npc_id
      )
    ) THEN
      RAISE EXCEPTION USING ERRCODE='PZ002', MESSAGE='NPC_PRIVATE_AGENDA_NOT_IN_GM_CONTEXT';
    END IF;
    v_seen := array_append(v_seen,v_npc_id);
  END LOOP;

  -- The existing V4 function performs room/GM authorization, receipt checks,
  -- memory shadow validation, mechanical writes and NE atomic writes.
  v_result := public.dnd_apply_gm_update_v4(
    p_room_code,p_gm_key,p_reply,p_update,p_world_state
  );

  -- Seed only after the mechanical and narrative transaction has been accepted.
  -- A replay can safely fill an agenda omitted by an earlier interrupted request.
  IF coalesce((v_result->>'ok')::boolean,false)
     AND v_result->>'narrative_status' IN ('applied','replayed') THEN
    SELECT id INTO v_room_id
      FROM public.dnd_rooms
     WHERE room_code=upper(trim(p_room_code))
       AND gm_key=trim(p_gm_key);
    IF v_room_id IS NULL THEN
      RAISE EXCEPTION 'NE_AUTH_REQUIRED: Oda veya GM anahtarı doğrulanamadı.';
    END IF;

    FOR v_item IN SELECT value FROM jsonb_array_elements(p_private_agenda_seeds)
    LOOP
      v_npc_id := v_item->>'npc_id';
      v_agenda := btrim(v_item->>'private_agenda');
      INSERT INTO public.narrative_npc_memory AS existing_agenda(
        room_id,npc_id,private_agenda,known_fact_refs,unaware_fact_refs
      )
      VALUES(v_room_id,v_npc_id,v_agenda,'[]'::jsonb,'[]'::jsonb)
      ON CONFLICT(room_id,npc_id) DO UPDATE
        SET private_agenda=EXCLUDED.private_agenda,
            updated_at=now()
        WHERE coalesce(btrim(existing_agenda.private_agenda),'')='';
      GET DIAGNOSTICS v_rows = ROW_COUNT;
      v_seeded := v_seeded + v_rows;
    END LOOP;
  END IF;

  RETURN v_result || jsonb_build_object('npc_private_agendas_seeded',v_seeded);
END;
$function$;

ALTER FUNCTION public.dnd_apply_gm_update_v4_with_npc_agendas(text,text,text,jsonb,text,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_apply_gm_update_v4_with_npc_agendas(text,text,text,jsonb,text,jsonb)
  FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.dnd_apply_gm_update_v4_with_npc_agendas(text,text,text,jsonb,text,jsonb)
  TO anon,authenticated,service_role;
COMMENT ON FUNCTION public.dnd_apply_gm_update_v4_with_npc_agendas(text,text,text,jsonb,text,jsonb)
  IS 'Calls the canonical V4/NE writer and seeds only empty GM-private NPC agendas in the same PostgreSQL transaction; existing GM-authored agendas are never overwritten.';

NOTIFY pgrst, 'reload schema';
COMMIT;
