-- D&D 5e 2014 Fighter Fighting Style choices.
-- Choices remain pending until ordinary GM sheet approval; attack and AC
-- mechanics read only the approved S-02 sheet.
BEGIN;

CREATE OR REPLACE FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(p_style text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
  SELECT coalesce(lower(btrim(p_style)) IN (
    'archery','defense','dueling','great_weapon_fighting','two_weapon_fighting'
  ),false)
$fn$;

CREATE OR REPLACE FUNCTION gm_s02.character_has_great_weapon_fighting_style_2014(p_character jsonb)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_text text;
BEGIN
  IF jsonb_typeof(p_character) IS DISTINCT FROM 'object' THEN RETURN false; END IF;
  v_text:=translate(lower(concat_ws(' ',
    coalesce(p_character->>'fightingStyle',''),
    coalesce(p_character->'fighterFightingStyles','[]'::jsonb)::text,
    coalesce(p_character->'classChoices','{}'::jsonb)::text,
    coalesce(p_character->>'features','')
  )),'çğıöşü','cgiosu');
  RETURN position('great_weapon_fighting' IN v_text)>0
      OR position('great weapon fighting' IN v_text)>0
      OR position('buyuk silah dovusu' IN v_text)>0;
END;
$fn$;

CREATE OR REPLACE FUNCTION gm_s02.resolve_great_weapon_fighting_die_2014(
  p_original integer,
  p_reroll integer,
  p_sides integer
) RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
PARALLEL SAFE
SET search_path=pg_catalog
AS $fn$
BEGIN
  IF p_sides NOT IN (4,6,8,10,12,20)
     OR p_original IS NULL OR p_original NOT BETWEEN 1 AND p_sides
     OR (p_reroll IS NOT NULL AND p_reroll NOT BETWEEN 1 AND p_sides) THEN
    RAISE EXCEPTION 'S02_GREAT_WEAPON_FIGHTING_DIE_INPUT_INVALID';
  END IF;
  IF p_original IN (1,2) AND p_reroll IS NOT NULL THEN
    RETURN jsonb_build_object(
      'discarded',p_original,'used',p_reroll,'die_sides',p_sides,'rerolled',true
    );
  END IF;
  RETURN jsonb_build_object(
    'discarded',NULL,'used',p_original,'die_sides',p_sides,'rerolled',false
  );
END;
$fn$;

CREATE OR REPLACE FUNCTION gm_s02.great_weapon_fighting_eligible_2014(
  p_character jsonb,
  p_weapon jsonb,
  p_is_ranged boolean DEFAULT false
) RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path=pg_catalog,gm_s02
AS $fn$
DECLARE
  v_properties jsonb;
BEGIN
  IF coalesce(p_is_ranged,true)
     OR NOT gm_s02.character_has_great_weapon_fighting_style_2014(p_character)
     OR jsonb_typeof(p_weapon) IS DISTINCT FROM 'object' THEN
    RETURN false;
  END IF;
  v_properties:=CASE
    WHEN jsonb_typeof(p_weapon #> '{snapshot,properties}')='array'
      THEN p_weapon #> '{snapshot,properties}'
    WHEN jsonb_typeof(p_weapon->'properties')='array'
      THEN p_weapon->'properties'
    ELSE '[]'::jsonb
  END;
  RETURN (v_properties ? '2H' OR v_properties ? 'TWO-HANDED' OR v_properties ? 'TWO HANDED')
      OR ((v_properties ? 'V' OR v_properties ? 'VERSATILE'
           OR v_properties ? 'ÇOK YÖNLÜ' OR v_properties ? 'COK YONLU')
          AND coalesce(p_weapon->>'twoHanded','false')='true');
END;
$fn$;

ALTER FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) OWNER TO postgres;
ALTER FUNCTION gm_s02.character_has_great_weapon_fighting_style_2014(jsonb) OWNER TO postgres;
ALTER FUNCTION gm_s02.resolve_great_weapon_fighting_die_2014(integer,integer,integer) OWNER TO postgres;
ALTER FUNCTION gm_s02.great_weapon_fighting_eligible_2014(jsonb,jsonb,boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_s02.fighter_fighting_style_is_valid_2014(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.character_has_great_weapon_fighting_style_2014(jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.resolve_great_weapon_fighting_die_2014(integer,integer,integer) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION gm_s02.great_weapon_fighting_eligible_2014(jsonb,jsonb,boolean) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_fighter_set_fighting_styles_v1(
  p_code text,
  p_invite text,
  p_style_ids text[]
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_player public.dnd_players%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_fighter_level integer;
  v_subclass text;
  v_expected integer;
  v_styles text[];
  v_approved_styles text[];
  v_missing_approved boolean;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_style_ids IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_STYLE_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;

  v_user:=gm_s02.uid();
  v_member:=gm_s02.member(v_room.id);

  SELECT * INTO v_player
    FROM public.dnd_players
   WHERE id=v_member AND room_id=v_room.id AND role='player'
   FOR UPDATE;
  IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'S02_FIGHTER_STYLE_PLAYER_NOT_FOUND';
  END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user THEN
    RAISE EXCEPTION 'S02_FIGHTER_STYLE_PLAYER_BINDING_INVALID';
  END IF;

  v_fighter_level:=gm_s02.fighter_action_surge_level_2014(v_player.character);
  IF v_fighter_level NOT BETWEEN 1 AND 20 THEN
    RAISE EXCEPTION 'S02_FIGHTER_STYLE_FIGHTER_LEVEL_REQUIRED';
  END IF;

  v_subclass:=translate(lower(btrim(coalesce(
    v_player.character->>'subclass',
    v_player.character->>'subclassId',
    v_player.character->>'subclass_id',''
  ))),'çğıöşü','cgiosu');
  v_expected:=CASE WHEN v_fighter_level>=10
       AND v_subclass IN ('champion','sampiyon') THEN 2 ELSE 1 END;

  v_styles:=ARRAY(
    SELECT lower(btrim(value))
      FROM unnest(p_style_ids) WITH ORDINALITY AS u(value,n)
     ORDER BY n
  );
  IF cardinality(v_styles)<>v_expected
     OR (SELECT count(DISTINCT style_id) FROM unnest(v_styles) AS choices(style_id))<>v_expected
     OR EXISTS (
       SELECT 1 FROM unnest(v_styles) AS chosen(style_id)
        WHERE NOT gm_s02.fighter_fighting_style_is_valid_2014(chosen.style_id)
     ) THEN
    RAISE EXCEPTION 'S02_FIGHTER_STYLE_EXACT_ALLOWED_CHOICE_REQUIRED';
  END IF;

  v_approved_styles:=CASE
    WHEN jsonb_typeof(v_binding.approved_sheet->'fighterFightingStyles')='array'
      THEN ARRAY(
        SELECT lower(btrim(value))
          FROM jsonb_array_elements_text(v_binding.approved_sheet->'fighterFightingStyles') AS choices(value)
      )
    ELSE ARRAY[]::text[]
  END;
  IF cardinality(v_approved_styles)>v_expected THEN
    RAISE EXCEPTION 'S02_FIGHTER_STYLE_APPROVED_CHOICES_EXCEED_LEVEL';
  END IF;
  SELECT EXISTS (
    SELECT 1 FROM unnest(v_approved_styles) AS approved(style_id)
     WHERE NOT (approved.style_id=ANY(v_styles))
  ) INTO v_missing_approved;
  IF v_missing_approved THEN
    RAISE EXCEPTION 'S02_FIGHTER_STYLE_PRIOR_APPROVED_CHOICES_MUST_BE_KEPT';
  END IF;

  UPDATE public.dnd_players
     SET character=jsonb_set(
       coalesce(character,'{}'::jsonb),
       '{fighterFightingStyles}',
       to_jsonb(v_styles),
       true
     )
   WHERE id=v_member AND room_id=v_room.id AND role='player';

  RETURN jsonb_build_object(
    'status','pending_gm_approval',
    'feature_key','fighter_fighting_style',
    'fighter_level',v_fighter_level,
    'required_choices',v_expected,
    'style_ids',to_jsonb(v_styles),
    'approved_style_ids',to_jsonb(v_approved_styles),
    'approval_required',true
  );
END;
$fn$;

ALTER FUNCTION public.s02_fighter_set_fighting_styles_v1(text,text,text[]) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_fighter_set_fighting_styles_v1(text,text,text[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_fighter_set_fighting_styles_v1(text,text,text[]) TO authenticated;

-- Make array-based, GM-approved style IDs visible only to the requesting player.
DO $patch_fighter_style_snapshot$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('public.s02_snapshot(text,text)'::regprocedure),
    E'\r',''
  );

  IF position('fighterFightingStylesApproved' IN v_definition)=0 THEN
    IF position('bardExpertiseSkillsApproved' IN v_definition)>0 THEN
      -- Newer Bard snapshot variant already carries approved character features.
      v_old:=$old$
            'bardExpertiseSkillsApproved',
            CASE WHEN jsonb_typeof(v_approved_sheet->'bardExpertiseSkillsApproved')='array'
              THEN v_approved_sheet->'bardExpertiseSkillsApproved' ELSE '[]'::jsonb END
$old$;
      v_new:=$new$
            'bardExpertiseSkillsApproved',
            CASE WHEN jsonb_typeof(v_approved_sheet->'bardExpertiseSkillsApproved')='array'
              THEN v_approved_sheet->'bardExpertiseSkillsApproved' ELSE '[]'::jsonb END,
            'fighterFightingStylesApproved',
            CASE WHEN jsonb_typeof(v_approved_sheet->'fighterFightingStyles')='array'
              THEN v_approved_sheet->'fighterFightingStyles' ELSE '[]'::jsonb END
$new$;
      IF position(v_old IN v_definition)=0 THEN
        RAISE EXCEPTION 'S02_FIGHTER_STYLE_SNAPSHOT_BARD_ANCHOR_MISSING';
      END IF;
      v_definition:=replace(v_definition,v_old,v_new);
    ELSE
      -- Canonical S-02 player-visibility snapshot used by the CI fixture.
      -- Add approved fighter styles to the requesting player's own character only.
      v_old:=E'  v_players jsonb;';
      v_new:=E'  v_players jsonb;\n  v_approved_fighter_styles jsonb;';
      IF position(v_old IN v_definition)=0 THEN
        RAISE EXCEPTION 'S02_FIGHTER_STYLE_SNAPSHOT_BASE_DECLARATION_MISSING';
      END IF;
      v_definition:=replace(v_definition,v_old,v_new);

      v_old:=E'  v_snapshot:=public.dnd_get_player_snapshot_v1(p_code,p_invite);';
      v_new:=v_old||E'\n  SELECT CASE WHEN jsonb_typeof(b.approved_sheet->''fighterFightingStyles'')=''array''\n'
        ||E'    THEN b.approved_sheet->''fighterFightingStyles'' ELSE ''[]''::jsonb END\n'
        ||E'    INTO v_approved_fighter_styles\n'
        ||E'    FROM gm_s02.bindings b WHERE b.room_id=v_room.id AND b.member_id=v_member;';
      IF position(v_old IN v_definition)=0 THEN
        RAISE EXCEPTION 'S02_FIGHTER_STYLE_SNAPSHOT_BASE_QUERY_MISSING';
      END IF;
      v_definition:=replace(v_definition,v_old,v_new);

      v_old:=E'case when p->>''id''=v_member::text then p';
      v_new:=E'CASE WHEN p->>''id''=v_member::text THEN jsonb_set(\n'
        ||E'      p,''{character}'',coalesce(p->''character'',''{}''::jsonb)||jsonb_build_object(\n'
        ||E'        ''fighterFightingStylesApproved'',coalesce(v_approved_fighter_styles,''[]''::jsonb)\n'
        ||E'      ),true)';
      IF position(v_old IN v_definition)=0 THEN
        RAISE EXCEPTION 'S02_FIGHTER_STYLE_SNAPSHOT_BASE_PLAYER_ANCHOR_MISSING';
      END IF;
      v_definition:=replace(v_definition,v_old,v_new);
    END IF;
  END IF;

  EXECUTE v_definition;
END;
$patch_fighter_style_snapshot$;

-- Extend existing style resolvers to consume the canonical fighterFightingStyles array.
DO $patch_fighter_style_resolvers$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=replace(
    pg_get_functiondef('gm_s02.character_has_two_weapon_fighting_style(jsonb)'::regprocedure),
    E'\r',''
  );
  v_old:=$old$
    coalesce(p_character->>'fightingStyle',''),
    coalesce(p_character->'classChoices','{}'::jsonb)::text,
$old$;
  v_new:=$new$
    coalesce(p_character->>'fightingStyle',''),
    coalesce(p_character->'fighterFightingStyles','[]'::jsonb)::text,
    coalesce(p_character->'classChoices','{}'::jsonb)::text,
$new$;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_STYLE_TWO_WEAPON_RESOLVER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=$old$
  RETURN position('two weapon fighting' IN v_text)>0
      OR position('two-weapon fighting' IN v_text)>0
      OR position('iki silahla savas' IN v_text)>0
      OR position('iki silahli dovus' IN v_text)>0;
$old$;
  v_new:=$new$
  RETURN position('two weapon fighting' IN v_text)>0
      OR position('two-weapon fighting' IN v_text)>0
      OR position('two_weapon_fighting' IN v_text)>0
      OR position('iki silahla savas' IN v_text)>0
      OR position('iki silahli dovus' IN v_text)>0;
$new$;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_STYLE_TWO_WEAPON_MATCHER_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;

  v_definition:=replace(
    pg_get_functiondef('gm_s02.character_armor_class_2014(jsonb)'::regprocedure),
    E'\r',''
  );
  v_old:=$old$
  v_style_text:=concat_ws(' ',p_character->>'fightingStyle',coalesce(p_character->'classChoices','{}'::jsonb)::text,p_character->>'features');
$old$;
  v_new:=$new$
  v_style_text:=concat_ws(' ',p_character->>'fightingStyle',
    coalesce(p_character->'fighterFightingStyles','[]'::jsonb)::text,
    coalesce(p_character->'classChoices','{}'::jsonb)::text,p_character->>'features');
$new$;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_STYLE_DEFENSE_AC_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_fighter_style_resolvers$;

-- Patch the current weapon roll function in place, preserving later armor,
-- size, ammunition, Two-Weapon, Extra Attack and Sneak Attack work.
DO $patch_fighter_weapon_style_attack$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  IF to_regprocedure('public.s02_roll_gm_weapon_attack_v1(text,text,integer)') IS NULL THEN
    RAISE EXCEPTION 'S02_FIGHTER_STYLE_WEAPON_ATTACK_RPC_REQUIRED';
  END IF;
  v_definition:=replace(
    pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure),
    E'\r',''
  );

  v_old:=E'  v_dueling boolean := false;';
  v_new:=v_old
    ||E'\n  v_great_weapon_fighting boolean := false;'
    ||E'\n  v_gwf_rerolls jsonb := ''[]''::jsonb;'
    ||E'\n  v_gwf_die_result jsonb;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_STYLE_ATTACK_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  IF v_ranged AND (v_fighting_style LIKE ''%archery%'' OR v_fighting_style LIKE ''%okçuluk%'' OR v_fighting_style LIKE ''%okculuk%'') THEN\n'
    ||E'    v_magic_attack:=v_magic_attack+2;\n'
    ||E'  END IF;';
  v_new:=E'  IF v_ranged AND (v_fighting_style LIKE ''%archery%'' OR v_fighting_style LIKE ''%okçuluk%'' OR v_fighting_style LIKE ''%okculuk%''\n'
    ||E'      OR coalesce(v_sheet->''fighterFightingStyles'',''[]''::jsonb) ? ''archery'') THEN\n'
    ||E'    v_magic_attack:=v_magic_attack+2;\n'
    ||E'  END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_STYLE_ARCHERY_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'  v_dueling:=NOT v_unarmed_strike AND NOT v_ranged AND NOT v_has_offhand AND NOT v_requires_two_hands\n'
    ||E'    AND v_weapon->>''equippedSlot''=''mainHand''\n'
    ||E'    AND (v_fighting_style LIKE ''%dueling%'' OR v_fighting_style LIKE ''%düello%'' OR v_fighting_style LIKE ''%duello%'');';
  v_new:=E'  v_dueling:=NOT v_unarmed_strike AND NOT v_ranged AND NOT v_has_offhand AND NOT v_requires_two_hands\n'
    ||E'    AND v_weapon->>''equippedSlot''=''mainHand''\n'
    ||E'    AND (v_fighting_style LIKE ''%dueling%'' OR v_fighting_style LIKE ''%düello%'' OR v_fighting_style LIKE ''%duello%''\n'
    ||E'      OR coalesce(v_sheet->''fighterFightingStyles'',''[]''::jsonb) ? ''dueling'');\n'
    ||E'  v_great_weapon_fighting:=gm_s02.great_weapon_fighting_eligible_2014(v_sheet,v_weapon,v_ranged);';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_STYLE_ATTACK_DUELING_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      v_natural_a:=1+floor(random()*v_dice_sides)::integer;\n'
    ||E'      v_damage_sum:=v_damage_sum+v_natural_a;\n'
    ||E'      v_damage_dice:=v_damage_dice||jsonb_build_array(v_natural_a);';
  v_new:=E'      v_natural_a:=1+floor(random()*v_dice_sides)::integer;\n'
    ||E'      v_gwf_die_result:=gm_s02.resolve_great_weapon_fighting_die_2014(\n'
    ||E'        v_natural_a,\n'
    ||E'        CASE WHEN v_great_weapon_fighting AND v_natural_a IN (1,2)\n'
    ||E'          THEN 1+floor(random()*v_dice_sides)::integer ELSE NULL END,\n'
    ||E'        v_dice_sides\n'
    ||E'      );\n'
    ||E'      v_natural_a:=(v_gwf_die_result->>''used'')::integer;\n'
    ||E'      IF coalesce((v_gwf_die_result->>''rerolled'')::boolean,false) THEN\n'
    ||E'        v_gwf_rerolls:=v_gwf_rerolls||jsonb_build_array(v_gwf_die_result);\n'
    ||E'      END IF;\n'
    ||E'      v_damage_sum:=v_damage_sum+v_natural_a;\n'
    ||E'      v_damage_dice:=v_damage_dice||jsonb_build_array(v_natural_a);';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_STYLE_ATTACK_DAMAGE_DIE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=E'      ''damage_magical'',v_damage_magical,';
  v_new:=v_old||E'\n'
    ||E'      ''great_weapon_fighting_eligible'',v_great_weapon_fighting,'
    ||E'\n      ''great_weapon_fighting_applied'',v_great_weapon_fighting AND v_hit,'
    ||E'\n      ''great_weapon_fighting_rerolls'',v_gwf_rerolls,';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_FIGHTER_STYLE_ATTACK_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_fighter_weapon_style_attack$;

NOTIFY pgrst,'reload schema';
COMMIT;
