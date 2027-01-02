-- D&D 5e 2014 College of Lore: Bonus Proficiencies (Ek Yeterlilikler).
-- The Bard selects three additional skills at level 3. The player records a
-- pending choice; the GM approval RPC merges those skills into S-02 ranks.
BEGIN;

CREATE OR REPLACE FUNCTION gm_s02.bard_lore_bonus_skill_is_valid_2014(p_skill text)
RETURNS boolean
LANGUAGE sql IMMUTABLE SECURITY DEFINER
SET search_path=pg_catalog
AS $fn$
  SELECT coalesce(p_skill,'') = ANY(ARRAY[
    'acrobatics','animal_handling','arcana','athletics','deception','history',
    'insight','intimidation','investigation','medicine','nature','perception',
    'performance','persuasion','religion','sleight_of_hand','stealth','survival'
  ]);
$fn$;
ALTER FUNCTION gm_s02.bard_lore_bonus_skill_is_valid_2014(text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.bard_lore_bonus_skill_is_valid_2014(text)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_bard_lore_set_bonus_skills_v1(
  p_code text,
  p_invite text,
  p_skill_keys text[]
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_character jsonb;
  v_level integer;
  v_subclass text;
  v_skills text[];
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_BARD_LORE_SKILLS_AUTH_REQUIRED';
  END IF;
  IF p_skill_keys IS NULL OR cardinality(p_skill_keys)<>3 THEN
    RAISE EXCEPTION 'S02_BARD_LORE_SKILLS_EXACTLY_THREE_REQUIRED';
  END IF;
  v_skills:=ARRAY(
    SELECT lower(trim(x))
      FROM unnest(p_skill_keys) WITH ORDINALITY AS u(x,n)
     ORDER BY n
  );
  IF (SELECT count(DISTINCT x) FROM unnest(v_skills) x)<>3
     OR EXISTS (
       SELECT 1 FROM unnest(v_skills) x
        WHERE NOT gm_s02.bard_lore_bonus_skill_is_valid_2014(x)
     ) THEN
    RAISE EXCEPTION 'S02_BARD_LORE_SKILLS_INVALID_OR_DUPLICATE';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;

  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();
  SELECT p.character INTO v_character
    FROM public.dnd_players p
    JOIN gm_s02.bindings b ON b.room_id=p.room_id AND b.member_id=p.id
   WHERE p.id=v_member AND p.room_id=v_room.id AND p.role='player'
     AND b.user_id=v_user
   FOR UPDATE OF p,b;
  IF NOT FOUND OR jsonb_typeof(v_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_BARD_LORE_SKILLS_MEMBER_NOT_FOUND';
  END IF;

  IF lower(translate(coalesce(v_character->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('bard','ozan','buyucu ozan')
     OR coalesce(v_character->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_BARD_LORE_SKILLS_BARD_REQUIRED';
  END IF;
  v_level:=(v_character->>'level')::integer;
  v_subclass:=lower(translate(coalesce(
    v_character->>'subclass',v_character->>'subclassName',v_character->>'subclassId',''
  ),'çğıöşü','cgiosu'));
  IF v_level<3 OR v_subclass NOT IN ('bilgi koleji','bilgi','lore','college of lore') THEN
    RAISE EXCEPTION 'S02_BARD_LORE_SKILLS_LORE_COLLEGE_LEVEL_THREE_REQUIRED';
  END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{bardLoreBonusSkills}',to_jsonb(v_skills),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';

  RETURN jsonb_build_object(
    'status','pending_gm_approval',
    'feature_key','bard_lore_bonus_proficiencies',
    'feature_name','Ek Yeterlilikler',
    'skills',to_jsonb(v_skills),
    'approval_required',true
  );
END;
$fn$;

ALTER FUNCTION public.s02_bard_lore_set_bonus_skills_v1(text,text,text[]) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_lore_set_bonus_skills_v1(text,text,text[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_lore_set_bonus_skills_v1(text,text,text[]) TO authenticated;

DO $patch_bard_lore_bonus_skill_approval$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_approve_sheet(text,text,uuid,jsonb)'::regprocedure),
    E'\r',''
  );

  v_old:=E'  v_expertise_limit integer;';
  v_new:=v_old
    || E'\n  v_subclass text;'
    || E'\n  v_lore_skills jsonb;'
    || E'\n  v_merged_ranks jsonb;'
    || E'\n  v_lore_skill text;'
    || E'\n  v_lore_rank integer;'
    || E'\n  v_lore_skill_count integer;'
    || E'\n  v_lore_unique_count integer;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_LORE_SKILLS_APPROVAL_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  -- This variable is used by all classes; initialize it before the Bard-only
  -- branch so the shared S-02 approval RPC preserves ranks for other classes.
  v_old:=E'  v_class:=lower(translate(coalesce(c->>''class'',''''),''çğıöşü'',''cgiosu''));';
  v_new:=v_old||E'\n  v_merged_ranks:=p_ranks;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_LORE_SKILLS_SHARED_APPROVAL_INITIALIZATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'    v_level:=(c->>''level'')::integer;'
    || E'\n    v_expertise_limit:=gm_s02.bard_expertise_limit_2014(v_level);'
    || E'\n    select count(*)::integer into v_expertise_count'
    || E'\n      from jsonb_each(p_ranks) x where x.value=''2''::jsonb;'
    || E'\n    if v_expertise_count>v_expertise_limit then'
    || E'\n      raise exception ''S02_BARD_EXPERTISE_LIMIT_EXCEEDED'';'
    || E'\n    end if;';
  v_new:=E'    v_level:=(c->>''level'')::integer;'
    || E'\n    v_expertise_limit:=gm_s02.bard_expertise_limit_2014(v_level);'
    || E'\n    v_subclass:=lower(translate(coalesce(c->>''subclass'',c->>''subclassName'',c->>''subclassId'',''''),''çğıöşü'',''cgiosu''));'
    || E'\n    v_lore_skills:=c->''bardLoreBonusSkills'';'
    || E'\n    IF v_subclass IN (''bilgi koleji'',''bilgi'',''lore'',''college of lore'') AND v_level>=3 THEN'
    || E'\n      IF jsonb_typeof(v_lore_skills) IS DISTINCT FROM ''array'' THEN'
    || E'\n        raise exception ''S02_BARD_LORE_BONUS_SKILLS_EXACTLY_THREE_REQUIRED'';'
    || E'\n      END IF;'
    || E'\n      IF jsonb_array_length(v_lore_skills)<>3 THEN'
    || E'\n        raise exception ''S02_BARD_LORE_BONUS_SKILLS_EXACTLY_THREE_REQUIRED'';'
    || E'\n      END IF;'
    || E'\n      SELECT count(*)::integer,count(DISTINCT value)::integer'
    || E'\n        INTO v_lore_skill_count,v_lore_unique_count'
    || E'\n        FROM jsonb_array_elements_text(v_lore_skills);'
    || E'\n      IF v_lore_skill_count<>3 OR v_lore_unique_count<>3 OR EXISTS ('
    || E'\n        SELECT 1 FROM jsonb_array_elements_text(v_lore_skills) s(value)'
    || E'\n         WHERE NOT gm_s02.bard_lore_bonus_skill_is_valid_2014(s.value)'
    || E'\n      ) THEN'
    || E'\n        raise exception ''S02_BARD_LORE_BONUS_SKILLS_INVALID_OR_DUPLICATE'';'
    || E'\n      END IF;'
    || E'\n      FOR v_lore_skill IN SELECT value FROM jsonb_array_elements_text(v_lore_skills)'
    || E'\n      LOOP'
    || E'\n        v_lore_rank:=coalesce(nullif(v_merged_ranks->>v_lore_skill,'''')::integer,0);'
    || E'\n        IF v_lore_rank=1 THEN'
    || E'\n          raise exception ''S02_BARD_LORE_BONUS_SKILL_ALREADY_PROFICIENT'';'
    || E'\n        ELSIF v_lore_rank=0 THEN'
    || E'\n          v_merged_ranks:=v_merged_ranks||jsonb_build_object(v_lore_skill,1);'
    || E'\n        END IF;'
    || E'\n      END LOOP;'
    || E'\n    END IF;'
    || E'\n    select count(*)::integer into v_expertise_count'
    || E'\n      from jsonb_each(v_merged_ranks) x where x.value=''2''::jsonb;'
    || E'\n    if v_expertise_count>v_expertise_limit then'
    || E'\n      raise exception ''S02_BARD_EXPERTISE_LIMIT_EXCEEDED'';'
    || E'\n    end if;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_LORE_BONUS_SKILLS_APPROVAL_LOGIC_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='jsonb_build_object(''s02SkillRanks'',p_ranks)';
  v_new:='jsonb_build_object(''s02SkillRanks'',v_merged_ranks)';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_LORE_BONUS_SKILLS_RANK_PERSISTENCE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END
$patch_bard_lore_bonus_skill_approval$;

COMMENT ON FUNCTION public.s02_bard_lore_set_bonus_skills_v1(text,text,text[])
  IS 'Player selects exactly three College of Lore bonus proficiencies at Bard level 3+; the selection remains pending until GM approval.';
NOTIFY pgrst,'reload schema';
COMMIT;
