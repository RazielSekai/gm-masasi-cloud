-- D&D 5e 2014 Bard Expertise player choices.
-- Players choose 2 proficient skills at Bard 3–9 and 4 at Bard 10+.
-- The choices remain pending until the GM's existing S-02 sheet approval.
BEGIN;

CREATE OR REPLACE FUNCTION public.s02_bard_expertise_set_choices_v1(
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
  v_limit integer;
  v_skills text[];
  v_existing text[];
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_AUTH_REQUIRED';
  END IF;
  IF p_skill_keys IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_EXACT_SKILL_COUNT_REQUIRED';
  END IF;

  v_skills:=ARRAY(
    SELECT lower(trim(x))
      FROM unnest(p_skill_keys) WITH ORDINALITY AS u(x,n)
     ORDER BY n
  );

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;

  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT p.character
    INTO v_character
    FROM public.dnd_players p
    JOIN gm_s02.bindings b ON b.room_id=p.room_id AND b.member_id=p.id
   WHERE p.id=v_member AND p.room_id=v_room.id AND p.role='player'
     AND b.user_id=v_user
   FOR UPDATE OF p,b;
  IF NOT FOUND OR jsonb_typeof(v_character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_MEMBER_NOT_FOUND';
  END IF;

  -- This is a pending player choice only. The GM approval RPC later checks
  -- every selected skill against current S-02 proficiency ranks before rank 2
  -- is committed, so unapproved character data cannot grant Expertise.
  IF translate(lower(btrim(coalesce(v_character->>'class',''))),'çğıöşü','cgiosu')
       NOT IN ('bard','ozan','buyucu ozan')
     OR coalesce(v_character->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_BARD_REQUIRED';
  END IF;
  v_level:=(v_character->>'level')::integer;
  IF v_level NOT BETWEEN 3 AND 20 THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_LEVEL_REQUIRED';
  END IF;
  v_limit:=gm_s02.bard_expertise_limit_2014(v_level);

  IF cardinality(v_skills)<>v_limit
     OR (SELECT count(DISTINCT x) FROM unnest(v_skills) x)<>v_limit
     OR EXISTS (
       SELECT 1 FROM unnest(v_skills) x
        WHERE NOT gm_s02.bard_lore_bonus_skill_is_valid_2014(x)
     ) THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_EXACT_SKILL_COUNT_REQUIRED';
  END IF;

  v_existing:=CASE
    WHEN jsonb_typeof(v_character->'bardExpertiseSkills')='array'
      THEN ARRAY(SELECT jsonb_array_elements_text(v_character->'bardExpertiseSkills'))
    ELSE ARRAY[]::text[]
  END;
  IF cardinality(v_existing)>0 AND EXISTS (
    SELECT 1 FROM unnest(v_existing) old_skill
     WHERE NOT (old_skill=ANY(v_skills))
  ) THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_PRIOR_CHOICES_MUST_BE_KEPT';
  END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{bardExpertiseSkills}',to_jsonb(v_skills),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';

  RETURN jsonb_build_object(
    'status','pending_gm_approval',
    'feature_key','bard_expertise',
    'feature_name','Ekspertiz',
    'skills',to_jsonb(v_skills),
    'approval_required',true,
    'maximum_choices',v_limit
  );
END;
$fn$;

ALTER FUNCTION public.s02_bard_expertise_set_choices_v1(text,text,text[]) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_expertise_set_choices_v1(text,text,text[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_expertise_set_choices_v1(text,text,text[]) TO authenticated;

-- Merge the player's pending Expertise choices into the existing GM-approved
-- rank map. Lore Bonus Proficiencies are merged first by migration 20270102173000.
DO $patch_bard_expertise_choices_approval$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_approve_sheet(text,text,uuid,jsonb)'::regprocedure),
    E'\r',''
  );

  v_old:=E'  v_lore_unique_count integer;';
  v_new:=v_old
    ||E'\n  v_bard_expertise_skills jsonb;'
    ||E'\n  v_bard_expertise_skill text;'
    ||E'\n  v_bard_expertise_rank integer;'
    ||E'\n  v_bard_expertise_count integer;'
    ||E'\n  v_bard_expertise_unique_count integer;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_APPROVAL_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'    END IF;\n    select count(*)::integer into v_expertise_count\n'
    ||E'      from jsonb_each(v_merged_ranks) x where x.value=''2''::jsonb;';
  v_new:=E'    END IF;\n'
    ||E'    IF v_level>=3 THEN\n'
    ||E'      v_bard_expertise_skills:=c->''bardExpertiseSkills'';\n'
    ||E'      IF jsonb_typeof(v_bard_expertise_skills) IS DISTINCT FROM ''array'' THEN\n'
    ||E'        raise exception ''S02_BARD_EXPERTISE_EXACT_SKILL_COUNT_REQUIRED'';\n'
    ||E'      END IF;\n'
    ||E'      IF jsonb_array_length(v_bard_expertise_skills)<>v_expertise_limit THEN\n'
    ||E'        raise exception ''S02_BARD_EXPERTISE_EXACT_SKILL_COUNT_REQUIRED'';\n'
    ||E'      END IF;\n'
    ||E'      SELECT count(*)::integer,count(DISTINCT value)::integer\n'
    ||E'        INTO v_bard_expertise_count,v_bard_expertise_unique_count\n'
    ||E'        FROM jsonb_array_elements_text(v_bard_expertise_skills);\n'
    ||E'      IF v_bard_expertise_count<>v_expertise_limit\n'
    ||E'         OR v_bard_expertise_unique_count<>v_expertise_limit THEN\n'
    ||E'        raise exception ''S02_BARD_EXPERTISE_EXACT_SKILL_COUNT_REQUIRED'';\n'
    ||E'      END IF;\n'
    ||E'      FOR v_bard_expertise_skill IN\n'
    ||E'        SELECT value FROM jsonb_array_elements_text(v_bard_expertise_skills)\n'
    ||E'      LOOP\n'
    ||E'        IF NOT gm_s02.bard_lore_bonus_skill_is_valid_2014(v_bard_expertise_skill) THEN\n'
    ||E'          raise exception ''S02_BARD_EXPERTISE_SKILL_INVALID'';\n'
    ||E'        END IF;\n'
    ||E'        v_bard_expertise_rank:=coalesce(nullif(v_merged_ranks->>v_bard_expertise_skill,'''')::integer,0);\n'
    ||E'        IF v_bard_expertise_rank=1 THEN\n'
    ||E'          v_merged_ranks:=v_merged_ranks||jsonb_build_object(v_bard_expertise_skill,2);\n'
    ||E'        ELSIF v_bard_expertise_rank<>2 THEN\n'
    ||E'          raise exception ''S02_BARD_EXPERTISE_SKILL_MUST_BE_PROFICIENT'';\n'
    ||E'        END IF;\n'
    ||E'      END LOOP;\n'
    ||E'    END IF;\n'
    ||E'    select count(*)::integer into v_expertise_count\n'
    ||E'      from jsonb_each(v_merged_ranks) x where x.value=''2''::jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_APPROVAL_MERGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_bard_expertise_choices_approval$;

-- Include only the requesting player's GM-approved skill ranks in their own
-- S-02 snapshot; other players remain metadata-only as in the original contract.
CREATE OR REPLACE FUNCTION public.s02_snapshot(p_code text,p_invite text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_snapshot jsonb;
  v_players jsonb;
  v_approved_ranks jsonb;
BEGIN
  v_room:=gm_s02.room(p_code);
  v_member:=gm_s02.member(v_room.id);
  IF v_room.invite_key IS DISTINCT FROM trim(p_invite) THEN
    RAISE EXCEPTION 'Oda doğrulanamadı';
  END IF;

  v_snapshot:=public.dnd_get_player_snapshot_v1(p_code,p_invite);
  SELECT b.approved_sheet->'s02SkillRanks'
    INTO v_approved_ranks
    FROM gm_s02.bindings b
   WHERE b.room_id=v_room.id AND b.member_id=v_member;

  SELECT coalesce(jsonb_agg(
    CASE WHEN p->>'id'=v_member::text THEN
      jsonb_set(
        p,'{character}',
        coalesce(p->'character','{}'::jsonb)
          ||jsonb_build_object(
            's02SkillRanks',
            CASE WHEN jsonb_typeof(v_approved_ranks)='object'
              THEN v_approved_ranks ELSE '{}'::jsonb END
          ),
        true
      )
    ELSE
      jsonb_build_object('id',p->'id','display_name',p->'display_name','role',p->'role')
    END
  ),'[]'::jsonb)
    INTO v_players
    FROM jsonb_array_elements(coalesce(v_snapshot->'players','[]'::jsonb)) p;

  RETURN jsonb_set(v_snapshot,'{players}',v_players)||jsonb_build_object('member_id',v_member);
END;
$fn$;

ALTER FUNCTION public.s02_snapshot(text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_snapshot(text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_snapshot(text,text) TO authenticated;

-- The GM review payload exposes the previously approved skill ranks so the
-- existing approval panel can prefill the player's Lore/Expertise selections.
CREATE OR REPLACE FUNCTION public.s02_review_sheet(
  p_code text,
  p_gm_key text,
  p_member uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02
AS $fn$
DECLARE
  v_room_id uuid:=gm_s02.gm(p_code,p_gm_key);
  v_result jsonb;
BEGIN
  SELECT jsonb_build_object(
    'character',p.character,
    'approved_sheet',b.approved_sheet,
    'revision',b.revision,
    'approved_revision',b.approved_revision,
    'approved',b.approved_sheet IS NOT NULL
      AND b.approved_revision=b.revision
  )
    INTO v_result
    FROM public.dnd_players p
    JOIN gm_s02.bindings b ON b.member_id=p.id
   WHERE p.id=p_member AND p.room_id=v_room_id AND b.room_id=v_room_id;
  IF v_result IS NULL THEN RAISE EXCEPTION 'Üyelik bulunamadı'; END IF;
  RETURN v_result;
END;
$fn$;

ALTER FUNCTION public.s02_review_sheet(text,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_review_sheet(text,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_review_sheet(text,text,uuid) TO authenticated;

COMMENT ON FUNCTION public.s02_bard_expertise_set_choices_v1(text,text,text[])
  IS '2014 Bard Expertise: player chooses two proficient skills at level 3–9 and four at level 10+, with GM approval committing rank 2.';
NOTIFY pgrst,'reload schema';
COMMIT;
 THEN
      RAISE EXCEPTION 'S02_BARD_EXPERTISE_SKILL_MUST_BE_PROFICIENT';
    END IF;
    v_rank:=(v_ranks->>v_skill)::integer;
    IF v_rank=2 THEN
      IF NOT (v_skill=ANY(v_existing)) THEN
        RAISE EXCEPTION 'S02_BARD_EXPERTISE_ALREADY_APPROVED';
      END IF;
    ELSIF v_rank<>1 THEN
      RAISE EXCEPTION 'S02_BARD_EXPERTISE_SKILL_MUST_BE_PROFICIENT';
    END IF;
  END LOOP;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),'{bardExpertiseSkills}',to_jsonb(v_skills),true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';

  RETURN jsonb_build_object(
    'status','pending_gm_approval',
    'feature_key','bard_expertise',
    'feature_name','Ekspertiz',
    'skills',to_jsonb(v_skills),
    'approval_required',true,
    'maximum_choices',v_limit
  );
END;
$fn$;

ALTER FUNCTION public.s02_bard_expertise_set_choices_v1(text,text,text[]) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_expertise_set_choices_v1(text,text,text[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_expertise_set_choices_v1(text,text,text[]) TO authenticated;

-- Merge the player's pending Expertise choices into the existing GM-approved
-- rank map. Lore Bonus Proficiencies are merged first by migration 20270102173000.
DO $patch_bard_expertise_choices_approval$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_approve_sheet(text,text,uuid,jsonb)'::regprocedure),
    E'\r',''
  );

  v_old:=E'  v_lore_unique_count integer;';
  v_new:=v_old
    ||E'\n  v_bard_expertise_skills jsonb;'
    ||E'\n  v_bard_expertise_skill text;'
    ||E'\n  v_bard_expertise_rank integer;'
    ||E'\n  v_bard_expertise_count integer;'
    ||E'\n  v_bard_expertise_unique_count integer;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_APPROVAL_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'    END IF;\n    select count(*)::integer into v_expertise_count\n'
    ||E'      from jsonb_each(v_merged_ranks) x where x.value=''2''::jsonb;';
  v_new:=E'    END IF;\n'
    ||E'    IF v_level>=3 THEN\n'
    ||E'      v_bard_expertise_skills:=c->''bardExpertiseSkills'';\n'
    ||E'      IF jsonb_typeof(v_bard_expertise_skills) IS DISTINCT FROM ''array'' THEN\n'
    ||E'        raise exception ''S02_BARD_EXPERTISE_EXACT_SKILL_COUNT_REQUIRED'';\n'
    ||E'      END IF;\n'
    ||E'      IF jsonb_array_length(v_bard_expertise_skills)<>v_expertise_limit THEN\n'
    ||E'        raise exception ''S02_BARD_EXPERTISE_EXACT_SKILL_COUNT_REQUIRED'';\n'
    ||E'      END IF;\n'
    ||E'      SELECT count(*)::integer,count(DISTINCT value)::integer\n'
    ||E'        INTO v_bard_expertise_count,v_bard_expertise_unique_count\n'
    ||E'        FROM jsonb_array_elements_text(v_bard_expertise_skills);\n'
    ||E'      IF v_bard_expertise_count<>v_expertise_limit\n'
    ||E'         OR v_bard_expertise_unique_count<>v_expertise_limit THEN\n'
    ||E'        raise exception ''S02_BARD_EXPERTISE_EXACT_SKILL_COUNT_REQUIRED'';\n'
    ||E'      END IF;\n'
    ||E'      FOR v_bard_expertise_skill IN\n'
    ||E'        SELECT value FROM jsonb_array_elements_text(v_bard_expertise_skills)\n'
    ||E'      LOOP\n'
    ||E'        IF NOT gm_s02.bard_lore_bonus_skill_is_valid_2014(v_bard_expertise_skill) THEN\n'
    ||E'          raise exception ''S02_BARD_EXPERTISE_SKILL_INVALID'';\n'
    ||E'        END IF;\n'
    ||E'        v_bard_expertise_rank:=coalesce(nullif(v_merged_ranks->>v_bard_expertise_skill,'''')::integer,0);\n'
    ||E'        IF v_bard_expertise_rank=1 THEN\n'
    ||E'          v_merged_ranks:=v_merged_ranks||jsonb_build_object(v_bard_expertise_skill,2);\n'
    ||E'        ELSIF v_bard_expertise_rank<>2 THEN\n'
    ||E'          raise exception ''S02_BARD_EXPERTISE_SKILL_MUST_BE_PROFICIENT'';\n'
    ||E'        END IF;\n'
    ||E'      END LOOP;\n'
    ||E'    END IF;\n'
    ||E'    select count(*)::integer into v_expertise_count\n'
    ||E'      from jsonb_each(v_merged_ranks) x where x.value=''2''::jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_EXPERTISE_APPROVAL_MERGE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_bard_expertise_choices_approval$;

COMMENT ON FUNCTION public.s02_bard_expertise_set_choices_v1(text,text,text[])
  IS '2014 Bard Expertise: player chooses two proficient skills at level 3–9 and four at level 10+, with GM approval committing rank 2.';
NOTIFY pgrst,'reload schema';
COMMIT;
