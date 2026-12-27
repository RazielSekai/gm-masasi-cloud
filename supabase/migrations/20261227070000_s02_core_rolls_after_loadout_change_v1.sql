-- Keep the last GM-approved sheet snapshot for tiered S-02 checks.
-- Inventory/AC changes make equipment-dependent actions stale, but must not
-- block checks, saves or initiative when the reviewed level and ability scores
-- are unchanged. Core build changes still require review.
BEGIN;

CREATE OR REPLACE FUNCTION gm_s02.character_roll_signature(p_character jsonb)
RETURNS jsonb
LANGUAGE sql
IMMUTABLE
SET search_path = 'pg_catalog'
AS $function$
  SELECT jsonb_build_object(
    'contract_version', 1,
    'level',
      CASE WHEN jsonb_typeof(p_character) = 'object'
        THEN p_character->'level' ELSE NULL END,
    'abilityScores',
      CASE WHEN jsonb_typeof(p_character) = 'object'
        THEN p_character->'abilityScores' ELSE NULL END
  );
$function$;

REVOKE ALL ON FUNCTION gm_s02.character_roll_signature(jsonb)
  FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION gm_s02.invalidate_sheet()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'pg_catalog'
AS $function$
BEGIN
  IF NEW.character IS DISTINCT FROM OLD.character
     AND gm_s02.character_approval_signature(NEW.character)
         IS DISTINCT FROM gm_s02.character_approval_signature(OLD.character) THEN
    -- Keep the last approved snapshot. The revision mismatch marks the full
    -- sheet stale; roll RPCs compare the fields they actually consume.
    UPDATE gm_s02.bindings
       SET revision = revision + 1
     WHERE room_id = NEW.room_id
       AND member_id = NEW.id;

    UPDATE gm_s02.permits
       SET revoked_at = now()
     WHERE room_id = NEW.room_id
       AND member_id = NEW.id
       AND revoked_at IS NULL;
  END IF;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION gm_s02.mark_revision()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'pg_catalog'
AS $function$
BEGIN
  IF NEW.approved_sheet IS NULL THEN
    NEW.approved_revision := NULL;
  ELSIF NEW.approved_sheet IS DISTINCT FROM OLD.approved_sheet THEN
    -- A newly approved snapshot is current at the binding's present revision.
    NEW.approved_revision := NEW.revision;
  ELSE
    -- Do not silently approve a retained snapshot when the live sheet changes.
    NEW.approved_revision := OLD.approved_revision;
  END IF;

  UPDATE gm_s02.permits
     SET revoked_at = now()
   WHERE member_id = NEW.member_id
     AND revoked_at IS NULL;

  RETURN NEW;
END;
$function$;

COMMENT ON FUNCTION gm_s02.character_roll_signature(jsonb)
IS 'S-02 ability-roll signature: only level and ability scores, the live inputs consumed by s02_roll_v2.';

COMMENT ON FUNCTION gm_s02.invalidate_sheet()
IS 'Retains the last GM-approved snapshot while marking changed sheets stale; current roll inputs are checked independently, and equipment-sensitive actions still require full approval.';

COMMENT ON FUNCTION gm_s02.mark_revision()
IS 'Only a changed approved_sheet refreshes approved_revision. Revision bumps preserve the prior approved snapshot and its older revision.';

DO $patch_roll_request$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition := replace(
    pg_get_functiondef('public.s02_roll_gm_request(text,text,text,text,integer)'::regprocedure),
    E'\r',
    ''
  );

  v_old := E'  if not found or v_binding.approved_sheet is null\n'
        || E'     or v_binding.approved_revision is distinct from v_binding.revision then\n'
        || E'    raise exception ''Karakter için güncel Oyun Yöneticisi onayı gerekli'';\n'
        || E'  end if;';

  v_new := E'  if not found or v_binding.approved_sheet is null\n'
        || E'     or gm_s02.character_roll_signature(\n'
        || E'          (select p.character from public.dnd_players p\n'
        || E'            where p.id = v_member and p.room_id = v_room.id)\n'
        || E'        ) is distinct from gm_s02.character_roll_signature(v_binding.approved_sheet) then\n'
        || E'    raise exception ''Karakter için güncel Oyun Yöneticisi onayı gerekli'';\n'
        || E'  end if;';

  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_ROLL_GM_REQUEST_APPROVAL_BLOCK_NOT_FOUND';
  END IF;

  v_definition := replace(v_definition, v_old, v_new);
  EXECUTE v_definition;
END;
$patch_roll_request$;

DO $patch_roll_core$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition := replace(
    pg_get_functiondef('public.s02_roll_v2(text,uuid,text)'::regprocedure),
    E'\r',
    ''
  );

  v_old := 'or b.approved_sheet is null or b.approved_revision is distinct from b.revision';
  v_new := E'or b.approved_sheet is null\n'
        || E'    or gm_s02.character_roll_signature(\n'
        || E'         (select p.character from public.dnd_players p\n'
        || E'           where p.id = m and p.room_id = r.id)\n'
        || E'       ) is distinct from gm_s02.character_roll_signature(b.approved_sheet)';

  IF position(v_old IN v_definition) = 0 THEN
    RAISE EXCEPTION 'S02_ROLL_V2_APPROVAL_BLOCK_NOT_FOUND';
  END IF;

  v_definition := replace(v_definition, v_old, v_new);
  EXECUTE v_definition;
END;
$patch_roll_core$;

NOTIFY pgrst, 'reload schema';
COMMIT;
