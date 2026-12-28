BEGIN;

-- One atomic, server-owned stack decrement shared by the character, S-02
-- approval and V5 encounter projections. No client quantity is trusted.
CREATE OR REPLACE FUNCTION gm_s02.consume_inventory_ammunition(
  p_inventory jsonb,
  p_instance_id text,
  p_expected_family text
) RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_items jsonb;
  v_next_items jsonb;
  v_item jsonb;
  v_index integer;
  v_quantity integer;
BEGIN
  IF p_instance_id IS NULL OR btrim(p_instance_id)='' THEN
    RAISE EXCEPTION 'V5_AMMUNITION_INSTANCE_ID_REQUIRED';
  END IF;
  IF jsonb_typeof(p_inventory) IS DISTINCT FROM 'object'
     OR jsonb_typeof(p_inventory->'items') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'V5_AMMUNITION_INVENTORY_INVALID';
  END IF;
  v_items:=p_inventory->'items';

  SELECT (x.ordinality-1)::integer,x.value
    INTO v_index,v_item
    FROM jsonb_array_elements(v_items) WITH ORDINALITY x(value,ordinality)
   WHERE coalesce(x.value->>'instanceId',x.value->>'instance_id')=p_instance_id
   LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'V5_AMMUNITION_INSTANCE_NOT_FOUND'; END IF;
  IF coalesce(v_item #>> '{snapshot,category}',v_item->>'category','')<>'ammunition' THEN
    RAISE EXCEPTION 'V5_AMMUNITION_INSTANCE_CATEGORY_INVALID';
  END IF;
  IF p_expected_family IS NULL OR gm_s02.ammunition_family(v_item) IS DISTINCT FROM p_expected_family THEN
    RAISE EXCEPTION 'V5_AMMUNITION_FAMILY_CHANGED_AFTER_ROLL';
  END IF;
  IF coalesce(v_item->>'quantity','') !~ '^[0-9]+$' THEN
    RAISE EXCEPTION 'V5_AMMUNITION_QUANTITY_INVALID';
  END IF;
  v_quantity:=(v_item->>'quantity')::integer;
  IF v_quantity<1 THEN RAISE EXCEPTION 'V5_AMMUNITION_DEPLETED'; END IF;

  IF v_quantity>1 THEN
    v_next_items:=jsonb_set(
      v_items,
      ARRAY[v_index::text,'quantity'],
      to_jsonb(v_quantity-1),
      false
    );
  ELSE
    SELECT coalesce(jsonb_agg(x.value ORDER BY x.ordinality),'[]'::jsonb)
      INTO v_next_items
      FROM jsonb_array_elements(v_items) WITH ORDINALITY x(value,ordinality)
     WHERE x.ordinality<>v_index+1;
  END IF;
  RETURN jsonb_set(p_inventory,'{items}',v_next_items,true);
END;
$fn$;

ALTER FUNCTION gm_s02.consume_inventory_ammunition(jsonb,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.consume_inventory_ammunition(jsonb,text,text) FROM PUBLIC,anon,authenticated,service_role;

-- Ammunition is expended on every attempted attack, hit or miss. Consume it
-- only in the same transaction that successfully applies the signed V5
-- Combat Owner receipt, so a failed Combat commit cannot lose ammunition.
DO $patch_v5_ammunition$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)') IS NULL THEN
    RAISE NOTICE 'V5 S-02 attack apply RPC not installed in this fixture; ammo decrement helper installed.';
    RETURN;
  END IF;

  v_definition:=replace(
    pg_get_functiondef('public.gm_v5_apply_s02_weapon_attack_receipt_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,uuid,text,text,uuid)'::regprocedure),
    E'\r',''
  );

  v_old:=E'  v_idem text;';
  v_new:=v_old||E'\n  v_ammunition_instance_id text;\n  v_ammunition_family text;\n  v_player_character jsonb;\n  v_approved_sheet jsonb;\n  v_updated_inventory jsonb;\n  v_ammunition_consumed jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_AMMUNITION_VARIABLE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF v_result->>''status'' NOT IN (''committed'',''duplicate'') THEN\n'
    ||E'    RETURN v_result;\n'
    ||E'  END IF;';
  v_new:=v_old||E'\n\n'
    ||E'  v_ammunition_instance_id:=nullif(v_attack->>''ammunition_instance_id'','''');\n'
    ||E'  v_ammunition_family:=nullif(v_attack->>''ammunition_family'','''');\n'
    ||E'  IF coalesce((v_attack->>''ammunition_required'')::boolean,false) AND (v_ammunition_instance_id IS NULL OR v_ammunition_family IS NULL) THEN\n'
    ||E'    RAISE EXCEPTION ''V5_S02_AMMUNITION_REQUIRED_IN_ATTACK_RECEIPT'';\n'
    ||E'  END IF;\n'
    ||E'  IF v_ammunition_instance_id IS NOT NULL THEN\n'
    ||E'    SELECT character INTO v_player_character\n'
    ||E'      FROM public.dnd_players\n'
    ||E'     WHERE id=p_member_id AND room_id=p_room_id AND role=''player''\n'
    ||E'     FOR UPDATE;\n'
    ||E'    IF NOT FOUND OR jsonb_typeof(v_player_character->''inventoryState'') IS DISTINCT FROM ''object'' THEN\n'
    ||E'      RAISE EXCEPTION ''V5_S02_AMMUNITION_PLAYER_INVENTORY_MISSING'';\n'
    ||E'    END IF;\n'
    ||E'    v_updated_inventory:=gm_s02.consume_inventory_ammunition(v_player_character->''inventoryState'',v_ammunition_instance_id,v_ammunition_family);\n'
    ||E'    v_player_character:=jsonb_set(v_player_character,''{inventoryState}'',v_updated_inventory,true);\n'
    ||E'    UPDATE public.dnd_players SET character=v_player_character\n'
    ||E'     WHERE id=p_member_id AND room_id=p_room_id AND role=''player'';\n'
    ||E'    IF NOT FOUND THEN RAISE EXCEPTION ''V5_S02_AMMUNITION_PLAYER_WRITE_FAILED''; END IF;\n'
    ||E'\n'
    ||E'    SELECT approved_sheet INTO v_approved_sheet\n'
    ||E'      FROM gm_s02.bindings\n'
    ||E'     WHERE room_id=p_room_id AND member_id=p_member_id\n'
    ||E'     FOR UPDATE;\n'
    ||E'    IF NOT FOUND OR jsonb_typeof(v_approved_sheet->''inventoryState'') IS DISTINCT FROM ''object'' THEN\n'
    ||E'      RAISE EXCEPTION ''V5_S02_AMMUNITION_APPROVED_SHEET_MISSING'';\n'
    ||E'    END IF;\n'
    ||E'    v_updated_inventory:=gm_s02.consume_inventory_ammunition(v_approved_sheet->''inventoryState'',v_ammunition_instance_id,v_ammunition_family);\n'
    ||E'    v_approved_sheet:=jsonb_set(v_approved_sheet,''{inventoryState}'',v_updated_inventory,true);\n'
    ||E'    UPDATE gm_s02.bindings SET approved_sheet=v_approved_sheet\n'
    ||E'     WHERE room_id=p_room_id AND member_id=p_member_id\n'
    ||E'       AND approved_revision=revision;\n'
    ||E'    IF NOT FOUND THEN RAISE EXCEPTION ''V5_S02_AMMUNITION_APPROVED_SHEET_WRITE_FAILED''; END IF;\n'
    ||E'\n'
    ||E'    UPDATE gm_combat.combatant_states\n'
    ||E'       SET sheet_snapshot=jsonb_set(\n'
    ||E'             sheet_snapshot,''{inventoryState}'',\n'
    ||E'             gm_s02.consume_inventory_ammunition(sheet_snapshot->''inventoryState'',v_ammunition_instance_id,v_ammunition_family),true),\n'
    ||E'           resource_snapshot=jsonb_set(\n'
    ||E'             resource_snapshot,''{inventoryState}'',\n'
    ||E'             gm_s02.consume_inventory_ammunition(resource_snapshot->''inventoryState'',v_ammunition_instance_id,v_ammunition_family),true),\n'
    ||E'           updated_at=clock_timestamp()\n'
    ||E'     WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=p_member_id::text;\n'
    ||E'    IF NOT FOUND THEN RAISE EXCEPTION ''V5_S02_AMMUNITION_COMBATANT_WRITE_FAILED''; END IF;\n'
    ||E'    v_ammunition_consumed:=jsonb_build_object(\n'
    ||E'      ''instance_id'',v_ammunition_instance_id,\n'
    ||E'      ''name'',coalesce(v_attack->>''ammunition_name'',''Mühimmat''),\n'
    ||E'      ''quantity_consumed'',1\n'
    ||E'    );\n'
    ||E'    v_result:=v_result||jsonb_build_object(''ammunition_consumed'',v_ammunition_consumed);\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'V5_AMMUNITION_APPLY_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_v5_ammunition$;

NOTIFY pgrst,'reload schema';
COMMIT;
