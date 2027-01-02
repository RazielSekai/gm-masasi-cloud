-- D&D 5e 2014 Monk Perfect Self: when a level-20 Monk rolls initiative
-- with no Ki points remaining, regain 4 Ki points in the initiative commit.
BEGIN;

ALTER TABLE gm_s02.class_feature_resources
  DROP CONSTRAINT IF EXISTS class_feature_resources_feature_key_check;
ALTER TABLE gm_s02.class_feature_resources
  ADD CONSTRAINT class_feature_resources_feature_key_check
  CHECK (feature_key IN ('second_wind','barbarian_rage','monk_ki'));

CREATE OR REPLACE FUNCTION gm_combat.apply_monk_perfect_self_on_initiative_2014(
  p_room_id uuid,p_encounter_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $function$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_actor jsonb;
  v_member uuid;
  v_player public.dnd_players%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_resource gm_s02.class_feature_resources%ROWTYPE;
  v_class text;
  v_level integer;
  v_ki_sheet jsonb;
  v_current_ki integer;
  v_character jsonb;
  v_character_resources jsonb;
  v_approved_sheet jsonb;
  v_binding_revision bigint;
  v_binding_approved_revision bigint;
  v_resource_snapshot jsonb;
  v_ki_state jsonb;
  v_results jsonb:='[]'::jsonb;
  v_now timestamptz:=clock_timestamp();
BEGIN
  IF p_room_id IS NULL OR p_encounter_id IS NULL THEN
    RAISE EXCEPTION 'MONK_PERFECT_SELF_INITIATIVE_SCOPE_REQUIRED';
  END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.status<>'active'
     OR v_encounter.initiative_state->>'status'<>'active' THEN
    RAISE EXCEPTION 'MONK_PERFECT_SELF_ACTIVE_INITIATIVE_REQUIRED';
  END IF;

  FOR v_actor IN
    SELECT x.value
      FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v_encounter.roster_snapshot->'players')='array'
          THEN v_encounter.roster_snapshot->'players' ELSE '[]'::jsonb END
      ) AS x(value)
     ORDER BY x.value->>'actor_id'
  LOOP
    IF coalesce(v_actor->>'actor_id','') !~
       '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' THEN
      RAISE EXCEPTION 'MONK_PERFECT_SELF_ROSTER_ACTOR_INVALID';
    END IF;
    v_member:=(v_actor->>'actor_id')::uuid;

    SELECT * INTO v_binding
      FROM gm_s02.bindings
     WHERE room_id=p_room_id AND member_id=v_member
     FOR UPDATE;
    IF NOT FOUND OR v_binding.approved_sheet IS NULL
       OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
      RAISE EXCEPTION 'MONK_PERFECT_SELF_APPROVED_SHEET_REQUIRED actor=%',v_member;
    END IF;

    SELECT * INTO v_player
      FROM public.dnd_players
     WHERE id=v_member AND room_id=p_room_id AND role='player'
     FOR UPDATE;
    IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object'
       OR gm_s02.character_roll_signature(v_player.character)
            IS DISTINCT FROM gm_s02.character_roll_signature(v_binding.approved_sheet) THEN
      RAISE EXCEPTION 'MONK_PERFECT_SELF_CHARACTER_APPROVAL_MISMATCH actor=%',v_member;
    END IF;

    v_class:=regexp_replace(
      translate(lower(btrim(coalesce(
        v_binding.approved_sheet->>'class',
        v_binding.approved_sheet->>'className',''
      ))),'çğıöşü','cgiosu'),
      '[^a-z0-9]','','g'
    );
    IF v_class NOT IN ('monk','kesis','kesish') THEN
      CONTINUE;
    END IF;
    IF coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$' THEN
      RAISE EXCEPTION 'MONK_PERFECT_SELF_LEVEL_INVALID actor=%',v_member;
    END IF;
    v_level:=(v_binding.approved_sheet->>'level')::integer;
    IF v_level NOT BETWEEN 1 AND 20 THEN
      RAISE EXCEPTION 'MONK_PERFECT_SELF_LEVEL_OUT_OF_RANGE actor=%',v_member;
    END IF;
    IF v_level<>20 THEN
      CONTINUE;
    END IF;

    SELECT * INTO v_state
      FROM gm_combat.combatant_states
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id
       AND actor_id=v_member::text AND actor_type='player'
     FOR UPDATE;
    IF NOT FOUND OR v_state.source_revision IS DISTINCT FROM v_binding.revision THEN
      RAISE EXCEPTION 'MONK_PERFECT_SELF_COMBATANT_REVISION_MISMATCH actor=%',v_member;
    END IF;

    SELECT * INTO v_resource
      FROM gm_s02.class_feature_resources
     WHERE room_id=p_room_id AND member_id=v_member AND feature_key='monk_ki'
     FOR UPDATE;
    IF FOUND THEN
      v_current_ki:=v_resource.uses_remaining;
    ELSE
      v_ki_sheet:=coalesce(
        v_binding.approved_sheet #> '{classResources,monk.ki}',
        v_player.character #> '{classResources,monk.ki}',
        '{}'::jsonb
      );
      v_current_ki:=v_level;
      IF coalesce(v_ki_sheet->>'current','') ~ '^[0-9]{1,2}$' THEN
        v_current_ki:=(v_ki_sheet->>'current')::integer;
      END IF;
    END IF;

    IF v_current_ki NOT BETWEEN 0 AND v_level THEN
      RAISE EXCEPTION 'MONK_PERFECT_SELF_KI_SNAPSHOT_INVALID actor=% current=%',
        v_member,v_current_ki;
    END IF;
    IF v_current_ki<>0 THEN
      CONTINUE;
    END IF;

    INSERT INTO gm_s02.class_feature_resources(
      room_id,member_id,feature_key,maximum_uses,uses_remaining,reset_kind,source_revision,updated_at
    ) VALUES(
      p_room_id,v_member,'monk_ki',20,4,'short_or_long_rest',v_binding.revision,v_now
    )
    ON CONFLICT(room_id,member_id,feature_key) DO UPDATE
      SET maximum_uses=20,
          uses_remaining=4,
          reset_kind='short_or_long_rest',
          source_revision=EXCLUDED.source_revision,
          updated_at=EXCLUDED.updated_at;

    v_ki_state:=jsonb_build_object(
      'max',20,'current',4,'recharge','short_or_long_rest'
    );
    v_character_resources:=coalesce(v_player.character->'classResources','{}'::jsonb)
      ||jsonb_build_object('monk.ki',v_ki_state);
    v_character:=jsonb_set(v_player.character,'{classResources}',v_character_resources,true);
    UPDATE public.dnd_players
       SET character=v_character
     WHERE id=v_member AND room_id=p_room_id AND role='player';

    v_approved_sheet:=jsonb_set(
      coalesce(v_binding.approved_sheet,'{}'::jsonb),
      '{classResources}',
      coalesce(v_binding.approved_sheet->'classResources','{}'::jsonb)
        ||jsonb_build_object('monk.ki',v_ki_state),
      true
    );
    UPDATE gm_s02.bindings
       SET approved_sheet=v_approved_sheet,approved_revision=revision
     WHERE room_id=p_room_id AND member_id=v_member
     RETURNING revision,approved_revision,approved_sheet
       INTO v_binding_revision,v_binding_approved_revision,v_approved_sheet;
    IF v_binding_revision IS NULL
       OR v_binding_approved_revision IS DISTINCT FROM v_binding_revision THEN
      RAISE EXCEPTION 'MONK_PERFECT_SELF_APPROVED_SHEET_SYNC_FAILED actor=%',v_member;
    END IF;

    v_resource_snapshot:=jsonb_set(
      coalesce(v_state.resource_snapshot,'{}'::jsonb),
      '{monk_ki}',
      jsonb_build_object(
        'current',4,'maximum',20,'recharge','short_or_long_rest',
        'last_spent_turn_id',NULL
      ),
      true
    );
    UPDATE gm_combat.combatant_states
       SET sheet_snapshot=v_approved_sheet,
           source_revision=v_binding_revision,
           resource_snapshot=v_resource_snapshot,
           state_revision=state_revision+1,
           updated_at=v_now
     WHERE room_id=p_room_id AND encounter_id=p_encounter_id
       AND actor_id=v_member::text
       AND state_revision=v_state.state_revision;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'MONK_PERFECT_SELF_COMBATANT_SYNC_FAILED actor=%',v_member;
    END IF;

    v_results:=v_results||jsonb_build_array(jsonb_build_object(
      'actor_id',v_member::text,
      'feature_key','monk_perfect_self',
      'feature_name','Kusursuz Ruh',
      'ki_before',0,
      'ki_restored',4,
      'ki_remaining',4,
      'ki_maximum',20,
      'resource_reset','short_or_long_rest'
    ));
  END LOOP;

  RETURN v_results;
END;
$function$;
ALTER FUNCTION gm_combat.apply_monk_perfect_self_on_initiative_2014(uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_combat.apply_monk_perfect_self_on_initiative_2014(uuid,uuid)
  FROM PUBLIC,anon,authenticated,service_role;

DO $patch_initiative_commit$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition:=pg_get_functiondef(
    'public.gm_v5_commit_initiative_v1(uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb)'::regprocedure
  );

  v_old:=$old$
  v_receipt jsonb;
  v_commit_at timestamptz := clock_timestamp();
$old$;
  v_new:=$new$
  v_receipt jsonb;
  v_feature_results jsonb:='[]'::jsonb;
  v_commit_at timestamptz := clock_timestamp();
$new$;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'MONK_PERFECT_SELF_COMMIT_DECLARATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$
  UPDATE gm_combat.encounters
     SET status='active',initiative_state=v_state,
         revision=v_new_revision,updated_at=v_commit_at
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;
$old$;
  v_new:=$new$
  UPDATE gm_combat.encounters
     SET status='active',initiative_state=v_state,
         revision=v_new_revision,updated_at=v_commit_at
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;

  -- The active-status trigger seeds combatant rows above; Perfect Self then
  -- atomically synchronizes the restored resource into all player projections.
  v_feature_results:=gm_combat.apply_monk_perfect_self_on_initiative_2014(
    p_room_id,p_encounter_id
  );
$new$;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'MONK_PERFECT_SELF_COMMIT_INVOCATION_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$
    'initiative_state',v_state
  );
$old$;
  v_new:=$new$
    'initiative_state',v_state,
    'feature_results',v_feature_results
  );
$new$;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'MONK_PERFECT_SELF_RECEIPT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$
    jsonb_build_object('encounter_id',p_encounter_id,'initiative_state',v_state),
$old$;
  v_new:=$new$
    jsonb_build_object('encounter_id',p_encounter_id,'initiative_state',v_state,
      'feature_results',v_feature_results),
$new$;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'MONK_PERFECT_SELF_EVENT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$
      'initiative_state',v_state
    ),
$old$;
  v_new:=$new$
      'initiative_state',v_state,
      'feature_results',v_feature_results
    ),
$new$;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'MONK_PERFECT_SELF_OUTBOX_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$
    'initiative_state',v_state
  );
END;
$old$;
  v_new:=$new$
    'initiative_state',v_state,
    'feature_results',v_feature_results
  );
END;
$new$;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'MONK_PERFECT_SELF_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END;
$patch_initiative_commit$;

NOTIFY pgrst,'reload schema';
COMMIT;
