-- GM Masası V5 — authoritative PC/NPC combat state and atomic effect application.
-- Additive. Intended for isolated PostgreSQL 17 acceptance before any live rollout.
BEGIN;

CREATE TABLE gm_combat.combatant_states (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE RESTRICT,
  encounter_id uuid NOT NULL REFERENCES gm_combat.encounters(encounter_id) ON DELETE RESTRICT,
  actor_id text NOT NULL,
  actor_type text NOT NULL CHECK (actor_type IN ('player','npc')),
  display_name text NOT NULL CHECK (length(display_name) BETWEEN 1 AND 100),
  hit_points integer NOT NULL CHECK (hit_points >= 0),
  maximum_hit_points integer NOT NULL CHECK (maximum_hit_points >= 1),
  temporary_hit_points integer NOT NULL DEFAULT 0 CHECK (temporary_hit_points >= 0),
  armor_class integer NOT NULL CHECK (armor_class BETWEEN 0 AND 40),
  ability_scores jsonb NOT NULL CHECK (jsonb_typeof(ability_scores)='object'),
  defenses jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(defenses)='object'),
  conditions jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(conditions)='array'),
  source_revision bigint NOT NULL DEFAULT 1 CHECK (source_revision >= 1),
  state_revision bigint NOT NULL DEFAULT 1 CHECK (state_revision >= 1),
  sheet_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(sheet_snapshot)='object'),
  resource_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(resource_snapshot)='object'),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (encounter_id,actor_id),
  CONSTRAINT gm_combatant_state_room_actor_uq UNIQUE (room_id,encounter_id,actor_id),
  CONSTRAINT gm_combatant_state_hp_limit CHECK (hit_points <= maximum_hit_points)
);

CREATE INDEX gm_combatant_states_room_idx
  ON gm_combat.combatant_states(room_id,encounter_id,actor_type);

REVOKE ALL ON TABLE gm_combat.combatant_states FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE gm_combat.combatant_states OWNER TO postgres;
ALTER TABLE gm_combat.combatant_states ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION gm_combat.seed_encounter_combatants_v1()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat
AS $fn$
DECLARE
  v_actor jsonb;
  v_character jsonb;
  v_binding record;
  v_sheet jsonb;
  v_player public.dnd_players%ROWTYPE;
  v_profile gm_combat.npc_combat_profiles%ROWTYPE;
  v_actor_id text;
  v_name text;
  v_hp integer;
  v_max_hp integer;
  v_temp_hp integer;
  v_ac integer;
  v_abilities jsonb;
  v_defenses jsonb;
  v_conditions jsonb;
  v_revision bigint;
BEGIN
  IF NEW.status IS DISTINCT FROM 'active' OR NEW.initiative_state IS NULL
     OR OLD.status='active' THEN
    RETURN NEW;
  END IF;

  IF EXISTS (SELECT 1 FROM gm_combat.combatant_states WHERE encounter_id=NEW.encounter_id) THEN
    RAISE EXCEPTION 'V5_COMBATANT_STATE_ALREADY_SEEDED';
  END IF;

  FOR v_actor IN
    SELECT value FROM jsonb_array_elements(NEW.roster_snapshot->'players')
  LOOP
    v_actor_id:=v_actor->>'actor_id';
    IF v_actor_id IS NULL OR v_actor_id !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' THEN
      RAISE EXCEPTION 'V5_PC_ROSTER_ACTOR_INVALID';
    END IF;

    SELECT * INTO v_player
      FROM public.dnd_players
     WHERE id=v_actor_id::uuid AND room_id=NEW.room_id AND role='player'
     FOR SHARE;
    IF NOT FOUND OR jsonb_typeof(v_player.character) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'V5_PC_CHARACTER_NOT_FOUND';
    END IF;
    v_character:=v_player.character;

    SELECT * INTO v_binding
      FROM gm_s02.bindings
     WHERE room_id=NEW.room_id AND member_id=v_player.id
     FOR SHARE;
    IF NOT FOUND OR v_binding.approved_sheet IS NULL
       OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision
       OR jsonb_typeof(v_binding.approved_sheet->'abilityScores') IS DISTINCT FROM 'object'
       OR v_binding.approved_sheet->'abilityScores' IS DISTINCT FROM v_character->'abilityScores' THEN
      RAISE EXCEPTION 'V5_PC_CURRENT_S02_APPROVAL_REQUIRED';
    END IF;

    IF coalesce(v_character->>'hp','') !~ '^[0-9]{1,5}$'
       OR coalesce(v_character->>'maxHp','') !~ '^[0-9]{1,5}$'
       OR coalesce(v_character->>'tempHp','0') !~ '^[0-9]{1,5}$'
       OR coalesce(v_character->>'ac','') !~ '^[0-9]{1,2}$'
       OR (v_character->>'maxHp')::integer<1
       OR (v_character->>'hp')::integer NOT BETWEEN 0 AND (v_character->>'maxHp')::integer
       OR (v_character->>'ac')::integer NOT BETWEEN 0 AND 40 THEN
      RAISE EXCEPTION 'V5_PC_COMBAT_STATS_INVALID';
    END IF;

    v_hp:=(v_character->>'hp')::integer;
    v_max_hp:=(v_character->>'maxHp')::integer;
    v_temp_hp:=coalesce((v_character->>'tempHp')::integer,0);
    v_ac:=(v_character->>'ac')::integer;
    v_abilities:=v_binding.approved_sheet->'abilityScores';
    v_defenses:=coalesce(v_character->'defenses','{}'::jsonb);
    IF jsonb_typeof(v_defenses) IS DISTINCT FROM 'object' THEN v_defenses:='{}'::jsonb; END IF;
    v_conditions:=CASE WHEN jsonb_typeof(v_character->'conditions')='array'
      THEN v_character->'conditions' ELSE '[]'::jsonb END;
    v_name:=left(coalesce(nullif(btrim(v_player.display_name),''),v_actor_id),100);

    INSERT INTO gm_combat.combatant_states(
      room_id,encounter_id,actor_id,actor_type,display_name,
      hit_points,maximum_hit_points,temporary_hit_points,armor_class,
      ability_scores,defenses,conditions,source_revision,state_revision,
      sheet_snapshot,resource_snapshot
    ) VALUES (
      NEW.room_id,NEW.encounter_id,v_actor_id,'player',v_name,
      v_hp,v_max_hp,v_temp_hp,v_ac,v_abilities,v_defenses,v_conditions,
      greatest(v_binding.revision,1),1,
      v_binding.approved_sheet,
      jsonb_build_object(
        'spellcasting',coalesce(v_character->'spellcasting','{}'::jsonb),
        'inventoryState',coalesce(v_character->'inventoryState','{}'::jsonb),
        'turnEconomy',coalesce(v_character->'turnEconomy','{}'::jsonb)
      )
    );
  END LOOP;

  FOR v_actor IN
    SELECT value FROM jsonb_array_elements(NEW.roster_snapshot->'npcs')
  LOOP
    v_actor_id:=v_actor->>'actor_id';
    SELECT * INTO v_profile
      FROM gm_combat.npc_combat_profiles
     WHERE room_id=NEW.room_id AND actor_id=v_actor_id
       AND approved_by=NEW.created_by
     ORDER BY revision DESC LIMIT 1
     FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'V5_NPC_APPROVED_PROFILE_REQUIRED'; END IF;

    IF coalesce(v_profile.profile #>> '{statBlock,hitPoints,current}','') !~ '^[0-9]{1,5}$'
       OR coalesce(v_profile.profile #>> '{statBlock,hitPoints,maximum}','') !~ '^[0-9]{1,5}$'
       OR coalesce(v_profile.profile #>> '{statBlock,hitPoints,temporary}','0') !~ '^[0-9]{1,5}$'
       OR coalesce(v_profile.profile #>> '{statBlock,armorClass}','') !~ '^[0-9]{1,2}$'
       OR jsonb_typeof(v_profile.profile #> '{statBlock,abilityScores}') IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'V5_NPC_COMBAT_STATS_INVALID';
    END IF;

    v_hp:=(v_profile.profile #>> '{statBlock,hitPoints,current}')::integer;
    v_max_hp:=(v_profile.profile #>> '{statBlock,hitPoints,maximum}')::integer;
    v_temp_hp:=coalesce((v_profile.profile #>> '{statBlock,hitPoints,temporary}')::integer,0);
    v_ac:=(v_profile.profile #>> '{statBlock,armorClass}')::integer;
    IF v_max_hp<1 OR v_hp NOT BETWEEN 0 AND v_max_hp OR v_ac NOT BETWEEN 0 AND 40 THEN
      RAISE EXCEPTION 'V5_NPC_COMBAT_STATS_INVALID';
    END IF;

    v_abilities:=v_profile.profile #> '{statBlock,abilityScores}';
    v_defenses:=coalesce(v_profile.profile->'defenses','{}'::jsonb);
    IF jsonb_typeof(v_defenses) IS DISTINCT FROM 'object' THEN v_defenses:='{}'::jsonb; END IF;
    v_conditions:='[]'::jsonb;
    v_name:=left(coalesce(nullif(btrim(v_profile.profile->>'name'),''),v_actor_id),100);
    v_revision:=v_profile.revision;

    INSERT INTO gm_combat.combatant_states(
      room_id,encounter_id,actor_id,actor_type,display_name,
      hit_points,maximum_hit_points,temporary_hit_points,armor_class,
      ability_scores,defenses,conditions,source_revision,state_revision,
      sheet_snapshot,resource_snapshot
    ) VALUES (
      NEW.room_id,NEW.encounter_id,v_actor_id,'npc',v_name,
      v_hp,v_max_hp,v_temp_hp,v_ac,v_abilities,v_defenses,v_conditions,
      v_revision,1,v_profile.profile,
      jsonb_build_object('entityKind',v_profile.profile->>'entityKind')
    );
  END LOOP;

  IF (SELECT count(*) FROM gm_combat.combatant_states WHERE encounter_id=NEW.encounter_id)
     <> jsonb_array_length(NEW.roster_snapshot->'players') + jsonb_array_length(NEW.roster_snapshot->'npcs') THEN
    RAISE EXCEPTION 'V5_COMBATANT_STATE_ROSTER_INCOMPLETE';
  END IF;
  RETURN NEW;
END;
$fn$;

CREATE TRIGGER gm_combat_seed_encounter_combatants_v1
AFTER UPDATE OF status,initiative_state ON gm_combat.encounters
FOR EACH ROW
WHEN (NEW.status='active' AND NEW.initiative_state IS NOT NULL)
EXECUTE FUNCTION gm_combat.seed_encounter_combatants_v1();

CREATE OR REPLACE FUNCTION gm_combat.guard_player_hp_write_v1()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat
AS $fn$
BEGIN
  IF (OLD.character->'hp' IS DISTINCT FROM NEW.character->'hp'
      OR OLD.character->'maxHp' IS DISTINCT FROM NEW.character->'maxHp'
      OR OLD.character->'tempHp' IS DISTINCT FROM NEW.character->'tempHp'
      OR OLD.character->'conditions' IS DISTINCT FROM NEW.character->'conditions')
     AND current_setting('gm_combat.hp_write_authorized',true) IS DISTINCT FROM 'on'
     AND EXISTS (
       SELECT 1 FROM gm_combat.combatant_states s
        JOIN gm_combat.encounters e ON e.encounter_id=s.encounter_id
       WHERE s.room_id=NEW.room_id AND s.actor_id=NEW.id::text
         AND e.status IN ('active','paused')
     ) THEN
    RAISE EXCEPTION 'V5_COMBAT_OWNER_REQUIRED_FOR_HP_AND_CONDITION_WRITES';
  END IF;
  RETURN NEW;
END;
$fn$;

CREATE TRIGGER gm_combat_guard_player_hp_write_v1
BEFORE UPDATE OF character ON public.dnd_players
FOR EACH ROW
EXECUTE FUNCTION gm_combat.guard_player_hp_write_v1();

CREATE OR REPLACE FUNCTION public.gm_v5_get_combatant_states_v1(
  p_room_id uuid,
  p_encounter_id uuid,
  p_gm_user_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_states jsonb;
  v_count integer;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBATANT_STATE_READ_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_encounter_id IS NULL OR p_gm_user_id IS NULL THEN
    RAISE EXCEPTION 'V5_COMBATANT_STATE_READ_INPUT_INVALID';
  END IF;
  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
   FOR SHARE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.status NOT IN ('active','paused') THEN
    RETURN jsonb_build_object('status','not_found');
  END IF;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'actor_id',s.actor_id,
      'actor_type',s.actor_type,
      'display_name',s.display_name,
      'hit_points',s.hit_points,
      'maximum_hit_points',s.maximum_hit_points,
      'temporary_hit_points',s.temporary_hit_points,
      'armor_class',s.armor_class,
      'ability_scores',s.ability_scores,
      'conditions',s.conditions,
      'source_revision',s.source_revision,
      'state_revision',s.state_revision
    ) ORDER BY s.actor_type,s.actor_id),'[]'::jsonb),
    count(*)::integer
    INTO v_states,v_count
    FROM gm_combat.combatant_states s
   WHERE s.room_id=p_room_id AND s.encounter_id=p_encounter_id;

  RETURN jsonb_build_object(
    'status',CASE WHEN v_count=jsonb_array_length(v_encounter.roster_snapshot->'players')
                         +jsonb_array_length(v_encounter.roster_snapshot->'npcs')
                  THEN 'found' ELSE 'incomplete' END,
    'encounter_id',p_encounter_id,
    'encounter_revision',v_encounter.revision,
    'combatants',v_states,
    'combatant_count',v_count
  );
END;
$fn$;

ALTER FUNCTION public.gm_v5_get_combatant_states_v1(uuid,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.gm_v5_get_combatant_states_v1(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_get_combatant_states_v1(uuid,uuid,uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.gm_v5_apply_combat_effects_v1(
  p_room_id uuid,
  p_world_id uuid,
  p_campaign_id uuid,
  p_encounter_id uuid,
  p_expected_revision bigint,
  p_gm_user_id uuid,
  p_command_id uuid,
  p_operation_id uuid,
  p_request_id uuid,
  p_idempotency_key text,
  p_request_digest text,
  p_effects jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_combat,gm_s02
AS $fn$
DECLARE
  v_encounter gm_combat.encounters%ROWTYPE;
  v_existing gm_combat.owner_command_receipts%ROWTYPE;
  v_state gm_combat.combatant_states%ROWTYPE;
  v_effect jsonb;
  v_effect_type text;
  v_target text;
  v_source text;
  v_condition text;
  v_damage_type text;
  v_amount integer;
  v_raw integer;
  v_final integer;
  v_temp_absorbed integer;
  v_temp integer;
  v_hp integer;
  v_max_hp integer;
  v_heal integer;
  v_def jsonb;
  v_resistant boolean;
  v_immune boolean;
  v_vulnerable boolean;
  v_nonmagical boolean;
  v_conditions jsonb;
  v_sheet jsonb;
  v_character jsonb;
  v_skill_ranks jsonb;
  v_event_id uuid;
  v_event_ids uuid[] := ARRAY[]::uuid[];
  v_result_id uuid := gen_random_uuid();
  v_new_revision bigint;
  v_event_results jsonb := '[]'::jsonb;
  v_one jsonb;
  v_seq integer := 0;
  v_now timestamptz := clock_timestamp();
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres','supabase_admin') THEN
    RAISE EXCEPTION 'V5_COMBAT_EFFECTS_SERVICE_REQUIRED';
  END IF;
  IF p_room_id IS NULL OR p_world_id IS NULL OR p_campaign_id IS NULL
     OR p_encounter_id IS NULL OR p_expected_revision IS NULL OR p_expected_revision<1
     OR p_gm_user_id IS NULL OR p_command_id IS NULL OR p_operation_id IS NULL
     OR p_request_id IS NULL OR p_idempotency_key IS NULL
     OR length(p_idempotency_key) NOT BETWEEN 8 AND 180
     OR p_request_digest IS NULL OR p_request_digest !~ '^sha256:[0-9a-f]{64}$'
     OR jsonb_typeof(p_effects) IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_effects)<1 OR jsonb_array_length(p_effects)>8 THEN
    RAISE EXCEPTION 'V5_COMBAT_EFFECTS_INPUT_INVALID';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:room:' || p_room_id::text,0));
  PERFORM pg_advisory_xact_lock(hashtextextended(
    'gm_combat:idem:' || p_room_id::text || ':' || p_idempotency_key,0));

  SELECT * INTO v_existing FROM gm_combat.owner_command_receipts
   WHERE room_id=p_room_id AND idempotency_key=p_idempotency_key FOR UPDATE;
  IF FOUND THEN
    IF v_existing.request_digest<>p_request_digest OR v_existing.command_id<>p_command_id THEN
      RETURN jsonb_build_object('status','conflict','error_code','COMBAT_EFFECT_IDEMPOTENCY_KEY_REUSE');
    END IF;
    RETURN jsonb_build_object(
      'contract_version','GM_OWNER_RESULT_V1','status','duplicate',
      'request_id',p_request_id,'original_request_id',v_existing.request_id,
      'command_id',v_existing.command_id,'operation_id',v_existing.operation_id,
      'request_digest',v_existing.request_digest,'result_id',v_existing.result_id,
      'resulting_revision',v_existing.resulting_revision,
      'committed_event_ids',to_jsonb(v_existing.committed_event_ids),
      'receipt',v_existing.receipt,
      'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
        'action','do_not_retry','retry_after_ms',null)
    );
  END IF;

  SELECT * INTO v_encounter FROM gm_combat.encounters
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id
   FOR UPDATE;
  IF NOT FOUND OR v_encounter.created_by IS DISTINCT FROM p_gm_user_id
     OR v_encounter.world_id IS DISTINCT FROM p_world_id
     OR v_encounter.campaign_id IS DISTINCT FROM p_campaign_id
     OR v_encounter.status IS DISTINCT FROM 'active'
     OR v_encounter.revision IS DISTINCT FROM p_expected_revision THEN
    RETURN jsonb_build_object('contract_version','GM_OWNER_RESULT_V1','status','conflict',
      'error_code','COMBAT_ENCOUNTER_REVISION_OR_GM_MISMATCH');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM gm_combat.combatant_states WHERE encounter_id=p_encounter_id) THEN
    RAISE EXCEPTION 'V5_COMBATANT_STATE_NOT_SEEDED';
  END IF;

  FOR v_effect IN SELECT value FROM jsonb_array_elements(p_effects)
  LOOP
    IF jsonb_typeof(v_effect) IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'V5_COMBAT_EFFECT_ENTRY_INVALID';
    END IF;
    v_effect_type:=v_effect->>'type';
    v_target:=v_effect->>'target_actor_id';
    v_source:=nullif(v_effect->>'source_actor_id','');
    IF v_effect_type NOT IN ('damage','healing','temporary_hp','condition_add','condition_remove')
       OR v_target IS NULL OR length(v_target)>100
       OR (SELECT count(*) FROM jsonb_object_keys(v_effect)) NOT BETWEEN 3 AND 6 THEN
      RAISE EXCEPTION 'V5_COMBAT_EFFECT_ENTRY_INVALID';
    END IF;
    IF v_source IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM gm_combat.combatant_states
       WHERE encounter_id=p_encounter_id AND actor_id=v_source
    ) THEN RAISE EXCEPTION 'V5_COMBAT_EFFECT_SOURCE_NOT_IN_ENCOUNTER'; END IF;

    SELECT * INTO v_state FROM gm_combat.combatant_states
     WHERE encounter_id=p_encounter_id AND room_id=p_room_id AND actor_id=v_target
     FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'V5_COMBAT_EFFECT_TARGET_NOT_IN_ENCOUNTER'; END IF;

    v_hp:=v_state.hit_points;
    v_max_hp:=v_state.maximum_hit_points;
    v_temp:=v_state.temporary_hit_points;
    v_conditions:=v_state.conditions;
    v_def:=v_state.defenses;
    v_one:=jsonb_build_object(
      'target_actor_id',v_target,'actor_type',v_state.actor_type,
      'display_name',v_state.display_name,'type',v_effect_type,
      'before',jsonb_build_object('hp',v_hp,'temporary_hp',v_temp,'conditions',v_conditions)
    );

    IF v_effect_type IN ('damage','healing','temporary_hp') THEN
      IF coalesce(v_effect->>'amount','') !~ '^[0-9]{1,5}$' THEN
        RAISE EXCEPTION 'V5_COMBAT_EFFECT_AMOUNT_INVALID';
      END IF;
      v_amount:=(v_effect->>'amount')::integer;
      IF v_amount>99999 THEN RAISE EXCEPTION 'V5_COMBAT_EFFECT_AMOUNT_INVALID'; END IF;
    END IF;

    IF v_effect_type='damage' THEN
      v_damage_type:=lower(coalesce(v_effect->>'damage_type',''));
      IF v_damage_type NOT IN ('acid','bludgeoning','cold','fire','force','lightning',
        'necrotic','piercing','poison','psychic','radiant','slashing','thunder') THEN
        RAISE EXCEPTION 'V5_COMBAT_DAMAGE_TYPE_INVALID';
      END IF;
      IF v_effect ? 'magical' AND jsonb_typeof(v_effect->'magical') IS DISTINCT FROM 'boolean' THEN
        RAISE EXCEPTION 'V5_COMBAT_DAMAGE_MAGICAL_FLAG_INVALID';
      END IF;
      v_nonmagical:=coalesce((v_effect->>'magical')::boolean,true)=false
        OR coalesce((v_effect->>'nonmagical_weapon')::boolean,false);
      v_immune:=coalesce(v_def->'damageImmunities','[]'::jsonb) ? v_damage_type;
      v_resistant:=coalesce(v_def->'damageResistances','[]'::jsonb) ? v_damage_type
        OR coalesce((v_def->>'allDamageResistance')::boolean,false)
        OR (v_nonmagical AND coalesce((v_def->>'nonmagicalDamageResistance')::boolean,false));
      v_vulnerable:=coalesce(v_def->'damageVulnerabilities','[]'::jsonb) ? v_damage_type;
      v_raw:=v_amount;
      v_final:=CASE WHEN v_immune THEN 0
        WHEN v_resistant AND v_vulnerable THEN v_raw
        WHEN v_resistant THEN floor(v_raw::numeric/2)::integer
        WHEN v_vulnerable THEN v_raw*2 ELSE v_raw END;
      v_temp_absorbed:=least(v_temp,v_final);
      v_temp:=v_temp-v_temp_absorbed;
      v_hp:=greatest(0,v_hp-(v_final-v_temp_absorbed));
      v_one:=v_one || jsonb_build_object(
        'amount',v_amount,'damage_type',v_damage_type,'immune',v_immune,
        'resisted',v_resistant AND NOT v_vulnerable,
        'vulnerable',v_vulnerable AND NOT v_resistant,
        'final_damage',v_final,'temporary_hp_absorbed',v_temp_absorbed
      );
    ELSIF v_effect_type='healing' THEN
      v_hp:=least(v_max_hp,v_hp+v_amount);
      v_one:=v_one || jsonb_build_object('amount',v_amount,'healed',v_hp-v_state.hit_points);
    ELSIF v_effect_type='temporary_hp' THEN
      IF v_amount>v_temp THEN v_temp:=v_amount; END IF;
      v_one:=v_one || jsonb_build_object('amount',v_amount,'temporary_hp_granted',v_temp-v_state.temporary_hit_points);
    ELSIF v_effect_type IN ('condition_add','condition_remove') THEN
      v_condition:=lower(btrim(coalesce(v_effect->>'condition_id','')));
      IF v_condition='' OR length(v_condition)>60 OR v_condition !~ '^[a-z0-9_ -]+$' THEN
        RAISE EXCEPTION 'V5_COMBAT_CONDITION_INVALID';
      END IF;
      IF v_effect_type='condition_add' THEN
        IF coalesce(v_def->'conditionImmunities','[]'::jsonb) ? v_condition THEN
          v_one:=v_one || jsonb_build_object('condition_id',v_condition,'immune',true);
        ELSIF NOT EXISTS (
          SELECT 1 FROM jsonb_array_elements(v_conditions) c(value)
           WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))=v_condition
        ) THEN
          v_conditions:=v_conditions||jsonb_build_array(jsonb_build_object(
            'id',p_operation_id::text||':'||(v_seq+1)::text,
            'condition_id',v_condition,'applied_by','gm-v5-combat-owner',
            'applied_at_round',coalesce((v_encounter.initiative_state->>'round')::integer,1)
          ));
          v_one:=v_one||jsonb_build_object('condition_id',v_condition,'added',true);
        ELSE
          v_one:=v_one||jsonb_build_object('condition_id',v_condition,'added',false,'already_present',true);
        END IF;
      ELSE
        SELECT coalesce(jsonb_agg(c.value),'[]'::jsonb) INTO v_conditions
          FROM jsonb_array_elements(v_conditions) c(value)
         WHERE lower(coalesce(c.value->>'condition_id',c.value->>'conditionId',c.value #>> '{}'))<>v_condition;
        v_one:=v_one||jsonb_build_object('condition_id',v_condition,'removed',true);
      END IF;
    END IF;

    UPDATE gm_combat.combatant_states
       SET hit_points=v_hp,temporary_hit_points=v_temp,conditions=v_conditions,
           state_revision=state_revision+1,updated_at=v_now
     WHERE encounter_id=p_encounter_id AND actor_id=v_target;

    IF v_state.actor_type='player' THEN
      PERFORM set_config('gm_combat.hp_write_authorized','on',true);
      UPDATE public.dnd_players
         SET character=jsonb_set(
           jsonb_set(
             jsonb_set(coalesce(character,'{}'::jsonb),'{hp}',to_jsonb(v_hp),true),
             '{tempHp}',to_jsonb(v_temp),true
           ),
           '{conditions}',v_conditions,true
         )
       WHERE id=v_target::uuid AND room_id=p_room_id AND role='player';
      SELECT character INTO v_character FROM public.dnd_players
       WHERE id=v_target::uuid AND room_id=p_room_id;
      v_skill_ranks:=coalesce(v_state.sheet_snapshot->'s02SkillRanks','{}'::jsonb);
      UPDATE gm_s02.bindings
         SET approved_sheet=v_character||jsonb_build_object('s02SkillRanks',v_skill_ranks)
       WHERE room_id=p_room_id AND member_id=v_target::uuid;
      IF NOT FOUND THEN RAISE EXCEPTION 'V5_PC_S02_APPROVAL_SYNC_FAILED'; END IF;
      UPDATE gm_combat.combatant_states
         SET source_revision=(SELECT revision FROM gm_s02.bindings WHERE room_id=p_room_id AND member_id=v_target::uuid),
             sheet_snapshot=(SELECT approved_sheet FROM gm_s02.bindings WHERE room_id=p_room_id AND member_id=v_target::uuid)
       WHERE room_id=p_room_id AND encounter_id=p_encounter_id AND actor_id=v_target;
    END IF;

    v_seq:=v_seq+1;
    v_event_id:=gen_random_uuid();
    v_event_ids:=array_append(v_event_ids,v_event_id);
    v_one:=v_one||jsonb_build_object(
      'after',jsonb_build_object('hp',v_hp,'temporary_hp',v_temp,'conditions',v_conditions)
    );
    v_event_results:=v_event_results||jsonb_build_array(v_one);

    INSERT INTO gm_combat.domain_events(
      event_id,operation_id,command_id,aggregate_id,world_id,campaign_id,room_id,
      aggregate_revision,sequence_no,event_type,payload,visibility
    ) VALUES (
      v_event_id,p_operation_id,p_command_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,
      v_encounter.revision+1,v_seq,'combat.'||v_effect_type||'.applied',
      jsonb_build_object('operation_id',p_operation_id,'effect',v_one,'source_actor_id',v_source),
      'room'
    );
    INSERT INTO gm_combat.transactional_outbox(
      event_id,aggregate_id,world_id,campaign_id,room_id,aggregate_revision,topic,payload,status
    ) VALUES (
      v_event_id,p_encounter_id,p_world_id,p_campaign_id,p_room_id,v_encounter.revision+1,
      'combat.'||v_effect_type||'.applied',
      jsonb_build_object('event_id',v_event_id,'encounter_id',p_encounter_id,
        'aggregate_revision',v_encounter.revision+1,'event_type','combat.'||v_effect_type||'.applied',
        'effect',v_one),
      'pending'
    );
  END LOOP;

  v_new_revision:=v_encounter.revision+1;
  UPDATE gm_combat.encounters
     SET revision=v_new_revision,updated_at=v_now
   WHERE encounter_id=p_encounter_id AND room_id=p_room_id;

  INSERT INTO gm_combat.owner_command_receipts(
    command_id,operation_id,room_id,world_id,campaign_id,request_id,
    idempotency_key,request_digest,status,result_id,resulting_revision,
    committed_event_ids,receipt
  ) VALUES (
    p_command_id,p_operation_id,p_room_id,p_world_id,p_campaign_id,p_request_id,
    p_idempotency_key,p_request_digest,'committed',v_result_id,v_new_revision,
    v_event_ids,jsonb_build_object('encounter_id',p_encounter_id,'effects',v_event_results,
      'resulting_revision',v_new_revision,'status','committed')
  );

  RETURN jsonb_build_object(
    'contract_version','GM_OWNER_RESULT_V1','status','committed',
    'request_id',p_request_id,'command_id',p_command_id,'operation_id',p_operation_id,
    'request_digest',p_request_digest,'result_id',v_result_id,
    'owner_engine','combat','resulting_revision',v_new_revision,
    'committed_event_ids',to_jsonb(v_event_ids),
    'receipt',jsonb_build_object('encounter_id',p_encounter_id,'effects',v_event_results,
      'resulting_revision',v_new_revision,'status','committed'),
    'retry_policy',jsonb_build_object('retryable',false,'same_command_only',true,
      'action','do_not_retry','retry_after_ms',null),
    'completed_at',v_now
  );
END;
$fn$;

ALTER FUNCTION gm_combat.seed_encounter_combatants_v1() OWNER TO postgres;
ALTER FUNCTION gm_combat.guard_player_hp_write_v1() OWNER TO postgres;
ALTER FUNCTION public.gm_v5_get_combatant_states_v1(uuid,uuid,uuid) OWNER TO postgres;
ALTER FUNCTION public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.gm_v5_apply_combat_effects_v1(uuid,uuid,uuid,uuid,bigint,uuid,uuid,uuid,uuid,text,text,jsonb) TO service_role;

NOTIFY pgrst,'reload schema';
COMMIT;
