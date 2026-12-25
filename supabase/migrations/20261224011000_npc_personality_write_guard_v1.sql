-- GM Masası NPC Personality Write Guard V1
-- Validate NPC_PERSONALITY_PROFILE_V1 at the room-memory write boundary.
-- Applies to GM_UPDATE_V3/V4 and any other dnd_rooms.gm_memory writer.
-- No new memory store or player-facing read path.

BEGIN;

CREATE OR REPLACE FUNCTION public.dnd_npc_personality_profile_valid_v1(
  p_profile jsonb,
  p_expected_npc_id text
) RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path TO 'public','pg_temp'
AS $function$
DECLARE
  v_key text;
  v_allowed text[];
  v_max integer;
  v_array jsonb;
  v_item jsonb;
  v_seen text[];
  v_pair record;
BEGIN
  IF jsonb_typeof(p_profile) IS DISTINCT FROM 'object'
     OR char_length(p_profile::text)>1400
     OR jsonb_typeof(p_profile->'version') IS DISTINCT FROM 'number'
     OR p_profile->>'version' IS DISTINCT FROM '1'
     OR jsonb_typeof(p_profile->'npc_id') IS DISTINCT FROM 'string'
     OR p_profile->>'npc_id' IS DISTINCT FROM p_expected_npc_id
     OR p_expected_npc_id !~ '^npc:[a-z0-9]+(-[a-z0-9]+)*$'
     OR coalesce(p_profile->>'status','') NOT IN ('provisional','established')
     OR coalesce(p_profile->>'deception_tendency','') NOT IN ('rare','situational','habitual','predatory','unknown')
     OR coalesce(p_profile->>'empathy_scope','') NOT IN ('broad','selective','narrow','blunted','cruel','unknown')
     OR coalesce(p_profile->>'confidence','') NOT IN ('low','medium','high')
     OR jsonb_typeof(p_profile->'revision') IS DISTINCT FROM 'number'
     OR (p_profile->>'revision') !~ '^[1-9][0-9]{0,2}$'
     OR jsonb_typeof(p_profile->'primary_drive') IS DISTINCT FROM 'string'
     OR char_length(btrim(p_profile->>'primary_drive')) NOT BETWEEN 1 AND 120
     OR jsonb_typeof(p_profile->'secondary_drive') IS DISTINCT FROM 'string'
     OR char_length(p_profile->>'secondary_drive')>120
     OR jsonb_typeof(p_profile->'voice') IS DISTINCT FROM 'object'
     OR jsonb_typeof(p_profile #> '{voice,register}') IS DISTINCT FROM 'string'
     OR char_length(btrim(p_profile #>> '{voice,register}')) NOT BETWEEN 1 AND 48
     OR jsonb_typeof(p_profile #> '{voice,rhythm}') IS DISTINCT FROM 'string'
     OR char_length(btrim(p_profile #>> '{voice,rhythm}')) NOT BETWEEN 1 AND 48
     OR jsonb_typeof(p_profile->'evidence') IS DISTINCT FROM 'object' THEN
    RETURN false;
  END IF;

  IF (SELECT count(*) FROM jsonb_object_keys(p_profile))<>18
     OR EXISTS (
       SELECT 1 FROM jsonb_object_keys(p_profile) AS k(key)
       WHERE NOT (k.key=ANY(ARRAY[
         'version','npc_id','status','temperament','moral_style','social_strategy',
         'conflict_response','deception_tendency','empathy_scope','primary_drive',
         'secondary_drive','fears','vulnerabilities','boundaries','voice',
         'confidence','evidence','revision'
       ]::text[]))
     ) THEN
    RETURN false;
  END IF;

  IF (SELECT count(*) FROM jsonb_object_keys(p_profile->'voice'))<>2
     OR EXISTS (
       SELECT 1 FROM jsonb_object_keys(p_profile->'voice') AS k(key)
       WHERE k.key NOT IN ('register','rhythm')
     )
     OR (SELECT count(*) FROM jsonb_object_keys(p_profile->'evidence'))<>3
     OR EXISTS (
       SELECT 1 FROM jsonb_object_keys(p_profile->'evidence') AS k(key)
       WHERE k.key NOT IN ('observed','inferred','unknown')
     ) THEN
    RETURN false;
  END IF;

  FOR v_pair IN
    SELECT * FROM (VALUES
      ('temperament',ARRAY['patient','volatile','impulsive','reserved','expressive','suspicious','trusting','proud','humble','anxious','stoic','curious','calculating','reckless','disciplined','vain','cynical','warm','cold','empathetic','callous','jealous','resentful','fearful','gregarious','aloof']::text[],4),
      ('moral_style',ARRAY['compassionate','principled','dutiful','fair','pragmatic','self_serving','opportunistic','predatory','cruel','ruthless','conflicted','idealistic','loyalist','vengeful','merciful','corruptible','unknown']::text[],3),
      ('social_strategy',ARRAY['direct','diplomatic','charming','intimidating','manipulative','evasive','transactional','withdrawn','domineering','conciliatory','deceptive','sarcastic','cooperative','guarded','provocative','passive_aggressive']::text[],4),
      ('conflict_response',ARRAY['confront','bargain','withdraw','flee','deceive','manipulate','intimidate','appease','retaliate','protect','exploit','freeze','seek_allies','endure']::text[],3)
    ) AS t(field_name,allowed_values,max_items)
  LOOP
    v_array:=p_profile->v_pair.field_name;
    IF jsonb_typeof(v_array) IS DISTINCT FROM 'array'
       OR jsonb_array_length(v_array)>v_pair.max_items THEN
      RETURN false;
    END IF;
    v_seen:=ARRAY[]::text[];
    FOR v_item IN SELECT value FROM jsonb_array_elements(v_array) AS e(value)
    LOOP
      IF jsonb_typeof(v_item) IS DISTINCT FROM 'string'
         OR NOT ((v_item #>> '{}')=ANY(v_pair.allowed_values))
         OR (v_item #>> '{}')=ANY(v_seen) THEN
        RETURN false;
      END IF;
      v_seen:=array_append(v_seen,v_item #>> '{}');
    END LOOP;
  END LOOP;

  FOR v_pair IN
    SELECT * FROM (VALUES
      ('fears',3,90),
      ('vulnerabilities',3,90),
      ('boundaries',4,100),
      ('observed',4,160),
      ('inferred',4,160),
      ('unknown',4,120)
    ) AS t(field_name,max_items,max_length)
  LOOP
    v_array:=CASE
      WHEN v_pair.field_name IN ('observed','inferred','unknown') THEN p_profile #> ARRAY['evidence',v_pair.field_name]
      ELSE p_profile->v_pair.field_name
    END;
    IF jsonb_typeof(v_array) IS DISTINCT FROM 'array'
       OR jsonb_array_length(v_array)>v_pair.max_items THEN
      RETURN false;
    END IF;
    v_seen:=ARRAY[]::text[];
    FOR v_item IN SELECT value FROM jsonb_array_elements(v_array) AS e(value)
    LOOP
      IF jsonb_typeof(v_item) IS DISTINCT FROM 'string'
         OR char_length(btrim(v_item #>> '{}'))=0
         OR char_length(v_item #>> '{}')>v_pair.max_length
         OR (v_item #>> '{}')=ANY(v_seen) THEN
        RETURN false;
      END IF;
      v_seen:=array_append(v_seen,v_item #>> '{}');
    END LOOP;
  END LOOP;

  RETURN true;
EXCEPTION WHEN OTHERS THEN
  RETURN false;
END;
$function$;

REVOKE ALL ON FUNCTION public.dnd_npc_personality_profile_valid_v1(jsonb,text) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.dnd_npc_personality_memory_guard_v1()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public','pg_temp'
AS $function$
DECLARE
  v_old_npcs jsonb:='[]'::jsonb;
  v_new_npcs jsonb:='[]'::jsonb;
  v_old_npc jsonb;
  v_new_npc jsonb;
  v_old_profile jsonb;
  v_new_profile jsonb;
  v_npc_id text;
  v_old_revision integer;
  v_new_revision integer;
  v_new_observations integer;
  v_stable_changed boolean;
BEGIN
  IF jsonb_typeof(NEW.gm_memory->'npcs')='array' THEN
    v_new_npcs:=NEW.gm_memory->'npcs';
  ELSIF NEW.gm_memory ? 'npcs' AND jsonb_typeof(NEW.gm_memory->'npcs') IS DISTINCT FROM 'null' THEN
    RAISE EXCEPTION 'NPC_PERSONALITY_MEMORY_INVALID: gm_memory.npcs array olmalı.';
  END IF;

  IF TG_OP='UPDATE' THEN
    IF jsonb_typeof(OLD.gm_memory->'npcs')='array' THEN
      v_old_npcs:=OLD.gm_memory->'npcs';
    END IF;

    -- Once a profile exists it cannot disappear with an upsert, a delete, or a
    -- wholesale replacement of the NPC collection.
    FOR v_old_npc IN SELECT value FROM jsonb_array_elements(v_old_npcs) AS e(value)
    LOOP
      v_old_profile:=v_old_npc->'personality_profile_v1';
      IF v_old_profile IS NULL OR jsonb_typeof(v_old_profile)='null' THEN
        CONTINUE;
      END IF;

      v_npc_id:=coalesce(
        CASE WHEN v_old_npc->>'key' ~ '^npc:' THEN v_old_npc->>'key' END,
        CASE WHEN v_old_npc->>'id' ~ '^npc:' THEN v_old_npc->>'id' END,
        CASE WHEN v_old_npc->>'npc_id' ~ '^npc:' THEN v_old_npc->>'npc_id' END,
        v_old_profile->>'npc_id'
      );

      SELECT e.value INTO v_new_npc
      FROM jsonb_array_elements(v_new_npcs) AS e(value)
      WHERE coalesce(
        CASE WHEN e.value->>'key' ~ '^npc:' THEN e.value->>'key' END,
        CASE WHEN e.value->>'id' ~ '^npc:' THEN e.value->>'id' END,
        CASE WHEN e.value->>'npc_id' ~ '^npc:' THEN e.value->>'npc_id' END,
        e.value #>> '{personality_profile_v1,npc_id}'
      )=v_npc_id
      LIMIT 1;

      IF v_new_npc IS NULL THEN
        RAISE EXCEPTION 'NPC_PERSONALITY_IMMUTABLE: profilli NPC kaydı silinemez.';
      END IF;

      v_new_profile:=v_new_npc->'personality_profile_v1';
      IF v_new_profile IS NULL OR jsonb_typeof(v_new_profile)='null' THEN
        RAISE EXCEPTION 'NPC_PERSONALITY_IMMUTABLE: mevcut şahsiyet profili kaldırılamaz.';
      END IF;
      IF NOT public.dnd_npc_personality_profile_valid_v1(v_new_profile,v_npc_id) THEN
        RAISE EXCEPTION 'NPC_PERSONALITY_INVALID: şahsiyet profili şemaya veya NPC kimliğine uymuyor.';
      END IF;

      IF v_old_profile IS DISTINCT FROM v_new_profile THEN
        v_old_revision:=(v_old_profile->>'revision')::integer;
        v_new_revision:=(v_new_profile->>'revision')::integer;
        IF v_new_revision<>v_old_revision+1 THEN
          RAISE EXCEPTION 'NPC_PERSONALITY_REVISION: revision tam olarak bir artmalı.';
        END IF;
        IF v_old_profile->>'status'='established' AND v_new_profile->>'status'<>'established' THEN
          RAISE EXCEPTION 'NPC_PERSONALITY_REVISION: established profil provisional durumuna döndürülemez.';
        END IF;

        SELECT count(*) INTO v_new_observations
        FROM jsonb_array_elements_text(v_new_profile #> '{evidence,observed}') AS e(value)
        WHERE NOT ((v_old_profile #> '{evidence,observed}') ? e.value);
        IF v_new_observations<2 THEN
          RAISE EXCEPTION 'NPC_PERSONALITY_REVISION: en az iki yeni observed kanıt gerekir.';
        END IF;

        v_stable_changed:=
          (v_old_profile-ARRAY['status','confidence','evidence','revision']::text[])
          IS DISTINCT FROM
          (v_new_profile-ARRAY['status','confidence','evidence','revision']::text[]);
        IF NOT v_stable_changed
           AND NOT (v_old_profile->>'status'='provisional' AND v_new_profile->>'status'='established') THEN
          RAISE EXCEPTION 'NPC_PERSONALITY_REVISION: yeni kanıt kalıcı eğilim veya profil olgunlaşmasına yansımalı.';
        END IF;
      END IF;
    END LOOP;
  END IF;

  -- Every new or changed profile must be canonical and bound to its NPC identity.
  FOR v_new_npc IN SELECT value FROM jsonb_array_elements(v_new_npcs) AS e(value)
  LOOP
    v_new_profile:=v_new_npc->'personality_profile_v1';
    IF v_new_profile IS NULL OR jsonb_typeof(v_new_profile)='null' THEN
      CONTINUE;
    END IF;
    v_npc_id:=coalesce(
      CASE WHEN v_new_npc->>'key' ~ '^npc:' THEN v_new_npc->>'key' END,
      CASE WHEN v_new_npc->>'id' ~ '^npc:' THEN v_new_npc->>'id' END,
      CASE WHEN v_new_npc->>'npc_id' ~ '^npc:' THEN v_new_npc->>'npc_id' END,
      v_new_profile->>'npc_id'
    );
    IF NOT public.dnd_npc_personality_profile_valid_v1(v_new_profile,v_npc_id) THEN
      RAISE EXCEPTION 'NPC_PERSONALITY_INVALID: şahsiyet profili şemaya veya NPC kimliğine uymuyor.';
    END IF;
    -- A profile with no previous persisted profile is always a first profile.
    -- First profiles must start provisional at revision 1; only the revision
    -- path above may subsequently establish or revise them.
    IF NOT EXISTS (
      SELECT 1
      FROM jsonb_array_elements(v_old_npcs) AS old_entry(value)
      WHERE coalesce(
        CASE WHEN old_entry.value->>'key' ~ '^npc:' THEN old_entry.value->>'key' END,
        CASE WHEN old_entry.value->>'id' ~ '^npc:' THEN old_entry.value->>'id' END,
        CASE WHEN old_entry.value->>'npc_id' ~ '^npc:' THEN old_entry.value->>'npc_id' END,
        old_entry.value #>> '{personality_profile_v1,npc_id}'
      ) = v_npc_id
      AND jsonb_typeof(old_entry.value->'personality_profile_v1') = 'object'
    ) THEN
      IF v_new_profile->>'revision' IS DISTINCT FROM '1'
         OR v_new_profile->>'status' IS DISTINCT FROM 'provisional' THEN
        RAISE EXCEPTION 'NPC_PERSONALITY_INITIAL_PROFILE_INVALID: first profile requires revision=1 and status=provisional.';
      END IF;
    END IF;
  END LOOP;

  RETURN NEW;
END;
$function$;

ALTER FUNCTION public.dnd_npc_personality_memory_guard_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.dnd_npc_personality_memory_guard_v1() FROM PUBLIC,anon,authenticated;

DROP TRIGGER IF EXISTS dnd_npc_personality_memory_guard_v1_trigger ON public.dnd_rooms;
CREATE TRIGGER dnd_npc_personality_memory_guard_v1_trigger
BEFORE INSERT OR UPDATE OF gm_memory ON public.dnd_rooms
FOR EACH ROW EXECUTE FUNCTION public.dnd_npc_personality_memory_guard_v1();

COMMIT;
