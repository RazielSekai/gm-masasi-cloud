-- NPC Personality JSONB serialization parity V1
-- Match the 1,400-character compact JSON limit used by the TypeScript validator.
-- PostgreSQL jsonb::text adds separator whitespace; ignore only whitespace
-- outside JSON strings so spaces inside NPC-authored prose remain counted.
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
  v_profile_text text;
  v_profile_char text;
  v_compact_length integer:=0;
  v_inside_string boolean:=false;
  v_escaped boolean:=false;
  v_index integer;
BEGIN
  IF jsonb_typeof(p_profile) IS DISTINCT FROM 'object' THEN
    RETURN false;
  END IF;

  -- jsonb::text inserts formatting spaces between tokens while JavaScript
  -- JSON.stringify emits compact JSON. Count compact characters without
  -- stripping spaces that are part of NPC-authored text.
  v_profile_text:=p_profile::text;
  FOR v_index IN 1..char_length(v_profile_text) LOOP
    v_profile_char:=substr(v_profile_text,v_index,1);
    IF v_inside_string THEN
      -- JavaScript String.length counts astral Unicode characters as two UTF-16 units.
      IF ascii(v_profile_char)>65535 THEN
        v_compact_length:=v_compact_length+2;
      ELSE
        v_compact_length:=v_compact_length+1;
      END IF;
      IF v_escaped THEN
        v_escaped:=false;
      ELSIF v_profile_char=E'\\' THEN
        v_escaped:=true;
      ELSIF v_profile_char='"' THEN
        v_inside_string:=false;
      END IF;
    ELSIF v_profile_char='"' THEN
      v_compact_length:=v_compact_length+1;
      v_inside_string:=true;
    ELSIF v_profile_char NOT IN (' ',E'\\t',E'\\n',E'\\r') THEN
      v_compact_length:=v_compact_length+1;
    END IF;
  END LOOP;
  IF v_compact_length>1400 THEN
    RETURN false;
  END IF;

  IF jsonb_typeof(p_profile->'version') IS DISTINCT FROM 'number'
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

COMMIT;
