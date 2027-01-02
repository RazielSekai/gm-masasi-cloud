-- D&D 5e 2014 Bard: Expertise (Uzmanlık), level 3 and 10.
-- GM approval is the source of truth for skill ranks; Bard rank-2 skills
-- are constrained by the class feature progression before being accepted.
BEGIN;

CREATE OR REPLACE FUNCTION gm_s02.bard_expertise_limit_2014(p_level integer)
RETURNS integer
LANGUAGE sql IMMUTABLE SECURITY DEFINER
SET search_path=pg_catalog
AS $fn$
  SELECT CASE WHEN p_level>=10 THEN 4
              WHEN p_level>=3 THEN 2
              ELSE 0 END;
$fn$;
ALTER FUNCTION gm_s02.bard_expertise_limit_2014(integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.bard_expertise_limit_2014(integer)
  FROM PUBLIC,anon,authenticated,service_role;

DO $patch_bard_expertise_approval$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_approve_sheet(text,text,uuid,jsonb)'::regprocedure),
    E'\r',''
  );

  v_old:='declare r uuid := gm_s02.gm(p_code,p_gm_key); c jsonb;';
  v_new:='declare r uuid := gm_s02.gm(p_code,p_gm_key); c jsonb;'
    || E'\n  v_class text;'
    || E'\n  v_level integer;'
    || E'\n  v_expertise_count integer;'
    || E'\n  v_expertise_limit integer;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  if c is null or jsonb_typeof(c) <> ''object'' then raise exception ''Karakter bulunamadı''; end if;'
    || E'\n  update gm_s02.bindings set approved_sheet=c || jsonb_build_object(''s02SkillRanks'',p_ranks) where room_id=r and member_id=p_member;';
  v_new:=v_old;
  -- Keep the original player lock, then validate Expertise against the current
  -- sheet before the new skill ranks can be committed as GM-approved data.
  v_new:=E'  if c is null or jsonb_typeof(c) <> ''object'' then raise exception ''Karakter bulunamadı''; end if;'
    || E'\n  v_class:=lower(translate(coalesce(c->>''class'',''''),''çğıöşü'',''cgiosu''));'
    || E'\n  if v_class in (''bard'',''ozan'',''buyucu ozan'') then'
    || E'\n    if coalesce(c->>''level'','''') !~ ''^[1-9][0-9]?$'' then'
    || E'\n      raise exception ''S02_BARD_EXPERTISE_LEVEL_INVALID'';'
    || E'\n    end if;'
    || E'\n    v_level:=(c->>''level'')::integer;'
    || E'\n    v_expertise_limit:=gm_s02.bard_expertise_limit_2014(v_level);'
    || E'\n    select count(*)::integer into v_expertise_count'
    || E'\n      from jsonb_each(p_ranks) x where x.value=''2''::jsonb;'
    || E'\n    if v_expertise_count>v_expertise_limit then'
    || E'\n      raise exception ''S02_BARD_EXPERTISE_LIMIT_EXCEEDED'';'
    || E'\n    end if;'
    || E'\n  end if;'
    || E'\n  update gm_s02.bindings set approved_sheet=c || jsonb_build_object(''s02SkillRanks'',p_ranks) where room_id=r and member_id=p_member;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_APPROVAL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END
$patch_bard_expertise_approval$;

COMMENT ON FUNCTION gm_s02.bard_expertise_limit_2014(integer)
  IS 'D&D 5e 2014 Bard Expertise maximum: 0 before level 3, 2 at levels 3–9, 4 at level 10+.';
NOTIFY pgrst,'reload schema';
COMMIT;
