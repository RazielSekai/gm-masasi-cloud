-- S-02 character progression save: authenticated context, trusted projection,
-- single-class limit, digest conflict, service-role-only commit and approval semantics.
BEGIN;

DO $character_progression_save$
DECLARE
  v_room uuid := '10000000-0000-4000-8000-000000000001';
  v_member uuid := '20000000-0000-4000-8000-000000000001';
  v_user uuid := '71000000-0000-4000-8000-000000000001';
  v_context jsonb;
  v_candidate jsonb;
  v_sheet jsonb;
  v_resources jsonb;
  v_result jsonb;
  v_saved jsonb;
  v_old_digest text;
  v_replay_blocked boolean := false;
BEGIN
  IF to_regprocedure('public.s02_character_save_context_v1(text,text)') IS NULL
     OR to_regprocedure('public.gm_s02_save_character_progression_v1(text,text,uuid,uuid,text,jsonb,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'S02_CHARACTER_PROGRESSION_SAVE_RPC_MISSING';
  END IF;

  INSERT INTO auth.users(id) VALUES (v_user) ON CONFLICT (id) DO NOTHING;
  INSERT INTO gm_s02.bindings(room_id, member_id, user_id)
  VALUES (v_room, v_member, v_user)
  ON CONFLICT (member_id) DO UPDATE SET
    room_id = EXCLUDED.room_id,
    user_id = EXCLUDED.user_id;

  PERFORM set_config('request.jwt.claim.sub', v_user::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  PERFORM set_config('request.jwt.claims',
    jsonb_build_object('sub',v_user,'role','authenticated','is_anonymous',true)::text, true);

  v_context := public.s02_character_save_context_v1('GME2E01', 'fixture-invite-key-not-a-secret');
  IF v_context->>'member_id' IS DISTINCT FROM v_member::text
     OR v_context->>'character_digest' IS DISTINCT FROM md5((v_context->'character')::text) THEN
    RAISE EXCEPTION 'S02_CHARACTER_SAVE_CONTEXT_NOT_BOUND_TO_MEMBER';
  END IF;
  v_old_digest := v_context->>'character_digest';

  -- The privileged writer cannot be used with an ordinary authenticated token.
  BEGIN
    PERFORM public.gm_s02_save_character_progression_v1(
      'GME2E01', 'fixture-invite-key-not-a-secret', v_user, v_member, v_old_digest,
      v_context->'character', '{}'::jsonb
    );
    RAISE EXCEPTION 'S02_CHARACTER_PROGRESS_WRITER_ACCEPTED_AUTHENTICATED_ROLE';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  PERFORM set_config('request.jwt.claim.role', 'service_role', true);
  PERFORM set_config('request.jwt.claims', '{"role":"service_role","is_anonymous":false}', true);

  -- 27-point buy, standard Human +1s, and the existing server-owned currency/inventory.
  v_candidate := (v_context->'character') || jsonb_build_object(
    'name', 'Progression Fixture Hero',
    'class', 'Fighter',
    'race', 'Human',
    'raceVariant', 'standard',
    'background', 'Soldier',
    'abilityMethod', 'pointbuy',
    'baseAbilityScores', jsonb_build_object(
      'str',15,'dex',15,'con',15,'int',8,'wis',8,'cha',8
    ),
    'racialBonuses', jsonb_build_object(
      'str',1,'dex',1,'con',1,'int',1,'wis',1,'cha',1
    ),
    'asiBonuses', jsonb_build_object(
      'str',0,'dex',0,'con',0,'int',0,'wis',0,'cha',0
    ),
    'classFeatureBonuses', jsonb_build_object(
      'str',0,'dex',0,'con',0,'int',0,'wis',0,'cha',0
    ),
    'abilityScores', jsonb_build_object(
      'str',16,'dex',16,'con',16,'int',9,'wis',9,'cha',9
    ),
    'asiChoices', '[]'::jsonb,
    'featChoices', '[]'::jsonb,
    'subclass', '',
    'subclassName', '',
    'hp', 10,
    'maxHp', 10,
    'hitDie', 10
  );

  v_sheet := jsonb_build_object(
    'schemaVersion', 1,
    'ruleset', 'D&D 5e 2014',
    'totalLevel', 1,
    'classOrder', jsonb_build_array('fighter'),
    'classLevels', jsonb_build_object('fighter',1),
    'primaryClass', 'fighter',
    'proficiencyBonus', 2,
    'savingThrowProficiencies', jsonb_build_array('strength','constitution'),
    'abilityScores', jsonb_build_object(
      'strength',16,'dexterity',16,'constitution',16,
      'intelligence',9,'wisdom',9,'charisma',9
    ),
    'hitDice', jsonb_build_object('d10',1),
    'features', '[]'::jsonb,
    'featureCount', 0,
    'classes', jsonb_build_object('fighter',jsonb_build_object(
      'classLevel',1,'name','Savaşçı','hitDie',10,'features','[]'::jsonb
    )),
    'spellcasting', NULL,
    'pendingChoices', '[]'::jsonb
  );
  v_resources := jsonb_build_object(
    'fighter.second_wind', jsonb_build_object(
      'max',1,'current',0,'recharge','short_or_long_rest'
    )
  );

  v_result := public.gm_s02_save_character_progression_v1(
    'GME2E01',
    'fixture-invite-key-not-a-secret',
    v_user,
    v_member,
    v_old_digest,
    v_candidate,
    jsonb_build_object('sheet',v_sheet,'resources',v_resources)
  );

  IF v_result->>'status' IS DISTINCT FROM 'committed'
     OR v_result->>'class' IS DISTINCT FROM 'fighter'
     OR v_result->>'level' IS DISTINCT FROM '1' THEN
    RAISE EXCEPTION 'S02_CHARACTER_PROGRESSION_SAVE_NOT_COMMITTED: %', v_result;
  END IF;

  SELECT character INTO v_saved
    FROM public.dnd_players
   WHERE id = v_member AND room_id = v_room;

  IF v_saved->'classProgressionV1'->>'ruleset' IS DISTINCT FROM 'D&D 5e 2014'
     OR v_saved->'classLevels'->>'fighter' IS DISTINCT FROM '1'
     OR v_saved->'hitDice'->>'d10' IS DISTINCT FROM '1'
     OR v_saved->'classResources'->'fighter.second_wind'->>'current' IS DISTINCT FROM '0' THEN
    RAISE EXCEPTION 'S02_CHARACTER_PROGRESSION_OR_RESOURCE_STATE_NOT_PERSISTED';
  END IF;

  -- A resource spend is live play state; it must not invalidate the approved sheet.
  IF gm_s02.character_approval_signature(v_saved)
       IS DISTINCT FROM gm_s02.character_approval_signature(
         v_saved || jsonb_build_object(
           'classResources',
           jsonb_build_object('fighter.second_wind',jsonb_build_object('max',1,'current',1))
         )
       ) THEN
    RAISE EXCEPTION 'S02_CLASS_RESOURCE_BALANCE_INVALIDATED_APPROVAL_SIGNATURE';
  END IF;

  -- The derived progression itself is build state and remains approval-sensitive.
  IF gm_s02.character_approval_signature(v_saved)
       IS NOT DISTINCT FROM gm_s02.character_approval_signature(
         v_saved || jsonb_build_object(
           'classProgressionV1',
           (v_saved->'classProgressionV1') || jsonb_build_object('proficiencyBonus',3)
         )
       ) THEN
    RAISE EXCEPTION 'S02_CLASS_PROGRESSION_DID_NOT_AFFECT_APPROVAL_SIGNATURE';
  END IF;

  -- The original digest cannot be reused after a successful save.
  BEGIN
    PERFORM public.gm_s02_save_character_progression_v1(
      'GME2E01',
      'fixture-invite-key-not-a-secret',
      v_user,
      v_member,
      v_old_digest,
      v_candidate,
      jsonb_build_object('sheet',v_sheet,'resources',v_resources)
    );
  EXCEPTION WHEN serialization_failure THEN
    v_replay_blocked := true;
  END;
  IF NOT v_replay_blocked THEN
    RAISE EXCEPTION 'S02_CHARACTER_SAVE_STALE_DIGEST_WAS_ACCEPTED';
  END IF;

  IF has_function_privilege(
       'authenticated',
       'public.gm_s02_save_character_progression_v1(text,text,uuid,uuid,text,jsonb,jsonb)',
       'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'S02_CHARACTER_PROGRESSION_WRITER_GRANT_TOO_BROAD';
  END IF;
  -- Legacy standalone clients remain supported until the updated HTML is
  -- confirmed in use. Anonymous users must still have no direct write access.
  IF NOT has_function_privilege('authenticated', 'public.s02_save(text,text,jsonb)', 'EXECUTE') THEN
    RAISE EXCEPTION 'S02_LEGACY_CHARACTER_SAVE_COMPATIBILITY_PERMISSION_MISSING';
  END IF;
  IF has_function_privilege('anon', 'public.s02_save(text,text,jsonb)', 'EXECUTE') THEN
    RAISE EXCEPTION 'S02_LEGACY_CHARACTER_SAVE_ANON_GRANT_TOO_BROAD';
  END IF;
  IF NOT has_function_privilege(
       'authenticated',
       'public.s02_character_save_context_v1(text,text)',
       'EXECUTE'
     ) THEN
    RAISE EXCEPTION 'S02_CHARACTER_SAVE_CONTEXT_NOT_GRANTED_TO_AUTHENTICATED';
  END IF;

  RAISE NOTICE 'PASS: S-02 context is member-bound; progression save is service-role-only, single-class, digest-guarded, and class-resource changes preserve sheet approval.';
END;
$character_progression_save$;

ROLLBACK;
