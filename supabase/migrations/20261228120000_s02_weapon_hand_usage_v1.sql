BEGIN;

-- Resolve 2014 two-handed and versatile grip from the approved inventory snapshot.
-- The client grip flag is never trusted without the canonical weapon property.
CREATE OR REPLACE FUNCTION gm_s02.resolve_weapon_hand_usage(
  p_inventory jsonb,
  p_weapon jsonb
) RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path='pg_catalog'
AS $function$
DECLARE
  v_weapon_id text;
  v_properties jsonb;
  v_has_two_handed boolean;
  v_has_versatile boolean;
  v_requested_two_handed boolean := false;
  v_versatile_grip boolean := false;
  v_uses_two_hands boolean := false;
  v_hand_occupied boolean := false;
BEGIN
  IF jsonb_typeof(p_inventory) IS DISTINCT FROM 'object'
     OR jsonb_typeof(p_inventory->'items') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_ATTACK_HAND_USAGE_INVENTORY_INVALID';
  END IF;
  IF jsonb_typeof(p_weapon) IS DISTINCT FROM 'object'
     OR jsonb_typeof(p_weapon->'snapshot') IS DISTINCT FROM 'object'
     OR p_weapon #>> '{snapshot,category}' IS DISTINCT FROM 'weapon' THEN
    RAISE EXCEPTION 'S02_ATTACK_HAND_USAGE_WEAPON_INVALID';
  END IF;

  v_weapon_id:=coalesce(p_weapon->>'instanceId',p_weapon->>'instance_id');
  IF v_weapon_id IS NULL OR btrim(v_weapon_id)='' THEN
    RAISE EXCEPTION 'S02_ATTACK_HAND_USAGE_WEAPON_ID_REQUIRED';
  END IF;

  v_properties:=coalesce(
    p_weapon #> '{snapshot,properties}',
    p_weapon->'properties',
    '[]'::jsonb
  );
  IF jsonb_typeof(v_properties) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'S02_ATTACK_WEAPON_PROPERTIES_INVALID';
  END IF;

  IF p_weapon ? 'twoHanded'
     AND jsonb_typeof(p_weapon->'twoHanded') IS DISTINCT FROM 'boolean' THEN
    RAISE EXCEPTION 'S02_ATTACK_TWO_HANDED_FLAG_INVALID';
  END IF;
  v_requested_two_handed:=coalesce((p_weapon->>'twoHanded')::boolean,false);

  SELECT
    coalesce(bool_or(upper(btrim(property.value)) IN ('2H','TWO-HANDED','TWO HANDED')),false),
    coalesce(bool_or(upper(btrim(property.value)) IN ('V','VERSATILE','ÇOK YÖNLÜ','COK YONLU')),false)
  INTO v_has_two_handed,v_has_versatile
  FROM jsonb_array_elements_text(v_properties) property(value);

  IF v_requested_two_handed AND NOT v_has_versatile AND NOT v_has_two_handed THEN
    RAISE EXCEPTION 'S02_ATTACK_VERSATILE_GRIP_NOT_SUPPORTED';
  END IF;

  v_versatile_grip:=v_requested_two_handed AND v_has_versatile;
  v_uses_two_hands:=v_has_two_handed OR v_versatile_grip;

  IF v_versatile_grip
     AND coalesce(p_weapon #>> '{snapshot,versatileDamage}','')='' THEN
    RAISE EXCEPTION 'S02_ATTACK_VERSATILE_DAMAGE_MISSING';
  END IF;

  IF v_uses_two_hands THEN
    SELECT EXISTS (
      SELECT 1
        FROM jsonb_array_elements(p_inventory->'items') item(value)
       WHERE coalesce(item.value->>'instanceId',item.value->>'instance_id')
               IS DISTINCT FROM v_weapon_id
         AND (
           lower(btrim(coalesce(item.value->>'equippedSlot',''))) IN ('offhand','shield')
           OR lower(btrim(coalesce(
                item.value #>> '{snapshot,category}',
                item.value->>'category',
                ''
              )))='shield'
         )
         AND (
           coalesce(item.value->>'quantity','') !~ '^[0-9]+$'
           OR (item.value->>'quantity')::numeric>0
         )
    ) INTO v_hand_occupied;

    IF v_hand_occupied THEN
      RAISE EXCEPTION 'S02_ATTACK_TWO_HANDS_OCCUPIED';
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'uses_two_hands',v_uses_two_hands,
    'versatile_grip',v_versatile_grip,
    'two_handed_property',v_has_two_handed,
    'versatile_property',v_has_versatile
  );
END;
$function$;

ALTER FUNCTION gm_s02.resolve_weapon_hand_usage(jsonb,jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.resolve_weapon_hand_usage(jsonb,jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

-- Bind grip legality to the authoritative S-02 attack receipt.
DO $patch_s02_weapon_hand_usage$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL THEN
    RAISE EXCEPTION 'S02_WEAPON_HAND_USAGE_ATTACK_RPC_REQUIRED';
  END IF;

  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  v_old:=E'  v_dueling boolean := false;';
  v_new:=v_old||E'\n  v_grip_state jsonb;\n  v_requires_two_hands boolean := false;\n  v_versatile_grip boolean := false;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_WEAPON_HAND_USAGE_VARIABLE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF EXISTS (SELECT 1 FROM jsonb_array_elements(v_inventory->''items'') x(value)\n'
    ||E'      WHERE x.value->>''equippedSlot''=''offHand'' AND coalesce(x.value->>''quantity'',''0'')~''^[0-9]+$''\n'
    ||E'        AND (x.value->>''quantity'')::integer>0) THEN\n'
    ||E'    v_has_offhand:=true;\n'
    ||E'  END IF;';
  v_new:=v_old||E'\n'
    ||E'  v_grip_state:=gm_s02.resolve_weapon_hand_usage(v_inventory,v_weapon);\n'
    ||E'  v_requires_two_hands:=coalesce((v_grip_state->>''uses_two_hands'')::boolean,false);\n'
    ||E'  v_versatile_grip:=coalesce((v_grip_state->>''versatile_grip'')::boolean,false);';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_WEAPON_HAND_USAGE_RESOLUTION_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_dueling:=NOT v_ranged AND NOT v_has_offhand AND v_weapon->>''equippedSlot''=''mainHand''\n'
    ||E'    AND (v_fighting_style LIKE ''%dueling%'' OR v_fighting_style LIKE ''%düello%'' OR v_fighting_style LIKE ''%duello%'');';
  v_new:=E'  v_dueling:=NOT v_ranged AND NOT v_has_offhand AND NOT v_requires_two_hands\n'
    ||E'    AND v_weapon->>''equippedSlot''=''mainHand''\n'
    ||E'    AND (v_fighting_style LIKE ''%dueling%'' OR v_fighting_style LIKE ''%düello%'' OR v_fighting_style LIKE ''%duello%'');';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_WEAPON_HAND_USAGE_DUELING_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF coalesce(v_weapon->>''twoHanded'',''false'')=''true''\n'
    ||E'     AND coalesce(v_snapshot->>''versatileDamage'','''')<>'''' THEN\n'
    ||E'    v_damage_formula:=v_snapshot->>''versatileDamage'';\n'
    ||E'  END IF;';
  v_new:=E'  IF v_versatile_grip AND coalesce(v_snapshot->>''versatileDamage'','''')<>'''' THEN\n'
    ||E'    v_damage_formula:=v_snapshot->>''versatileDamage'';\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_WEAPON_HAND_USAGE_DAMAGE_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      ''weapon_instance_id'',v_weapon_id,''weapon_name'',v_weapon_name,\n'
    ||E'      ''damage_dice_formula'',v_damage_formula,';
  v_new:=E'      ''weapon_instance_id'',v_weapon_id,''weapon_name'',v_weapon_name,\n'
    ||E'      ''uses_two_hands'',v_requires_two_hands,\n'
    ||E'      ''versatile_grip'',v_versatile_grip,\n'
    ||E'      ''damage_dice_formula'',v_damage_formula,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_WEAPON_HAND_USAGE_RECEIPT_ANCHOR_NOT_FOUND';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_s02_weapon_hand_usage$;

NOTIFY pgrst,'reload schema';
COMMIT;
