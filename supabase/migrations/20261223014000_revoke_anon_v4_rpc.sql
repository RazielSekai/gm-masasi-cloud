REVOKE EXECUTE ON FUNCTION public.dnd_apply_gm_update_v4(text,text,text,jsonb,text)
FROM anon;

REVOKE EXECUTE ON FUNCTION public.dnd_get_gm_inventory_delta_v4(text,text,boolean)
FROM anon;

REVOKE EXECUTE ON FUNCTION public.dnd_record_memory_shadow_v1(
  text,text,uuid,integer,integer,uuid,bigint,
  jsonb,jsonb,jsonb,jsonb,jsonb,text
)
FROM anon;

NOTIFY pgrst, 'reload schema';