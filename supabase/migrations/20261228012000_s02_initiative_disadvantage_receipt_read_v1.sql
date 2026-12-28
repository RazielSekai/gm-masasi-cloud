BEGIN;

-- Validate the exact S-02 d20 semantics before V5 consumes an initiative receipt.
-- The selected natural must match the dice array and its server-authorized mode.
CREATE OR REPLACE FUNCTION gm_s02.valid_d20_roll_result(
  p_result jsonb,
  p_mode text
)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path = 'pg_catalog'
AS $function$
DECLARE
  v_dice jsonb;
  v_count integer;
  v_a integer;
  v_b integer;
  v_natural integer;
  v_modifier integer;
  v_total integer;
  v_expected integer;
BEGIN
  IF p_mode NOT IN ('normal','advantage','disadvantage')
     OR jsonb_typeof(p_result) IS DISTINCT FROM 'object'
     OR p_result->>'mode' IS DISTINCT FROM p_mode THEN
    RETURN false;
  END IF;

  v_dice := p_result->'dice';
  IF jsonb_typeof(v_dice) IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;

  v_count := jsonb_array_length(v_dice);
  IF (p_mode='normal' AND v_count<>1)
     OR (p_mode IN ('advantage','disadvantage') AND v_count<>2) THEN
    RETURN false;
  END IF;

  IF jsonb_typeof(v_dice->0) IS DISTINCT FROM 'number'
     OR coalesce(v_dice->>0,'') !~ '^[0-9]{1,2}$' THEN
    RETURN false;
  END IF;
  v_a := (v_dice->>0)::integer;
  IF v_a NOT BETWEEN 1 AND 20 THEN
    RETURN false;
  END IF;

  IF v_count=2 THEN
    IF jsonb_typeof(v_dice->1) IS DISTINCT FROM 'number'
       OR coalesce(v_dice->>1,'') !~ '^[0-9]{1,2}$' THEN
      RETURN false;
    END IF;
    v_b := (v_dice->>1)::integer;
    IF v_b NOT BETWEEN 1 AND 20 THEN
      RETURN false;
    END IF;
  END IF;

  IF coalesce(p_result->>'natural','') !~ '^[0-9]{1,2}$'
     OR coalesce(p_result->>'modifier','') !~ '^-?[0-9]{1,3}$'
     OR coalesce(p_result->>'total','') !~ '^-?[0-9]{1,3}$' THEN
    RETURN false;
  END IF;

  v_natural := (p_result->>'natural')::integer;
  v_modifier := (p_result->>'modifier')::integer;
  v_total := (p_result->>'total')::integer;

  v_expected := CASE p_mode
    WHEN 'advantage' THEN greatest(v_a,v_b)
    WHEN 'disadvantage' THEN least(v_a,v_b)
    ELSE v_a
  END;

  IF v_natural IS DISTINCT FROM v_expected
     OR v_total IS DISTINCT FROM v_natural+v_modifier THEN
    RETURN false;
  END IF;

  IF jsonb_typeof(p_result->'natural_20') IS DISTINCT FROM 'boolean'
     OR jsonb_typeof(p_result->'natural_1') IS DISTINCT FROM 'boolean'
     OR (p_result->>'natural_20')::boolean IS DISTINCT FROM (v_natural=20)
     OR (p_result->>'natural_1')::boolean IS DISTINCT FROM (v_natural=1) THEN
    RETURN false;
  END IF;

  RETURN true;
EXCEPTION WHEN OTHERS THEN
  RETURN false;
END;
$function$;

ALTER FUNCTION gm_s02.valid_d20_roll_result(jsonb,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.valid_d20_roll_result(jsonb,text) FROM PUBLIC,anon,authenticated;

DO $patch_initiative_receipt_reader$
DECLARE
  v_definition text;
  v_mode_anchor text := 'AND p.mode = ''normal''';
  v_result_anchor text := 'AND coalesce(r.result->>''mode'',''normal'') = ''normal''';
  v_mode_count integer;
  v_result_count integer;
  v_approval_anchor text := 'AND b.approved_revision = b.revision';
  v_approval_count integer;
BEGIN
  IF to_regprocedure('public.s02_get_gm_initiative_receipts_v1(uuid)') IS NULL THEN
    RAISE EXCEPTION 'S02_INITIATIVE_RECEIPT_READER_MISSING';
  END IF;

  v_definition := replace(
    pg_get_functiondef('public.s02_get_gm_initiative_receipts_v1(uuid)'::regprocedure),
    E'\r',''
  );

  v_mode_count := (length(v_definition)-length(replace(v_definition,v_mode_anchor,''))) / length(v_mode_anchor);
  v_result_count := (length(v_definition)-length(replace(v_definition,v_result_anchor,''))) / length(v_result_anchor);
  v_approval_count := (length(v_definition)-length(replace(v_definition,v_approval_anchor,''))) / length(v_approval_anchor);

  IF v_mode_count<>3 OR v_result_count<>3 OR v_approval_count<>3 THEN
    RAISE EXCEPTION 'S02_INITIATIVE_RECEIPT_MODE_ANCHORS_CHANGED: permit=% result=% approval=%',
      v_mode_count,v_result_count,v_approval_count;
  END IF;

  v_definition := replace(
    v_definition,
    v_mode_anchor,
    'AND p.mode IN (''normal'',''advantage'',''disadvantage'')'
  );

  v_definition := replace(
    v_definition,
    v_result_anchor,
    'AND gm_s02.valid_d20_roll_result(r.result,p.mode)'
  );

  -- Match the S-02 roll policy: current ability scores and level must still
  -- equal the GM-approved core signature; equipment-only revisions stay usable.
  v_definition := replace(
    v_definition,
    v_approval_anchor,
    'AND gm_s02.character_roll_signature(b.approved_sheet) IS NOT DISTINCT FROM '
    || 'gm_s02.character_roll_signature((SELECT p_current.character FROM public.dnd_players p_current '
    || 'WHERE p_current.id=b.member_id AND p_current.room_id=b.room_id))'
  );

  EXECUTE v_definition;
END;
$patch_initiative_receipt_reader$;

ALTER FUNCTION public.s02_get_gm_initiative_receipts_v1(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_get_gm_initiative_receipts_v1(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.s02_get_gm_initiative_receipts_v1(uuid) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
