-- D&D 5e 2014 Bard: Song of Rest (Şifa Ezgisi).
-- A Bard opts into one party-approved short-rest performance; each party member
-- who spends at least one Hit Die receives one additional Song of Rest die.
BEGIN;

CREATE TABLE gm_s02.bard_song_of_rest_performances_2014 (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  rest_request_id text NOT NULL CHECK (length(rest_request_id) BETWEEN 1 AND 120),
  bard_member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  bard_level integer NOT NULL CHECK (bard_level BETWEEN 2 AND 20),
  die_faces integer NOT NULL CHECK (die_faces IN (6,8,10,12)),
  sheet_revision bigint NOT NULL CHECK (sheet_revision >= 0),
  request_id uuid NOT NULL,
  performed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (room_id,rest_request_id),
  UNIQUE (room_id,bard_member_id,request_id)
);
ALTER TABLE gm_s02.bard_song_of_rest_performances_2014 OWNER TO postgres;
ALTER TABLE gm_s02.bard_song_of_rest_performances_2014 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.bard_song_of_rest_performances_2014
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_s02.bard_song_of_rest_die_faces_2014(p_level integer)
RETURNS integer
LANGUAGE sql IMMUTABLE SECURITY DEFINER SET search_path=pg_catalog
AS $fn$
  SELECT CASE WHEN p_level>=17 THEN 12
              WHEN p_level>=13 THEN 10
              WHEN p_level>=9 THEN 8
              ELSE 6 END;
$fn$;
REVOKE ALL ON FUNCTION gm_s02.bard_song_of_rest_die_faces_2014(integer)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_bard_song_of_rest_perform_v1(
  p_code text,
  p_invite text,
  p_rest_request_id text,
  p_request_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_user uuid;
  v_binding gm_s02.bindings%ROWTYPE;
  v_request_data jsonb;
  v_existing gm_s02.bard_song_of_rest_performances_2014%ROWTYPE;
  v_missing integer;
  v_level integer;
  v_die_faces integer;
  v_performance_id uuid;
BEGIN
  IF current_setting('request.jwt.claim.role',true) IS DISTINCT FROM 'authenticated'
     OR p_rest_request_id IS NULL OR length(p_rest_request_id) NOT BETWEEN 1 AND 120
     OR p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_AUTH_OR_INPUT_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code)) AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;
  v_member:=gm_s02.member(v_room.id);
  v_user:=gm_s02.uid();

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.user_id IS DISTINCT FROM v_user
     OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_APPROVED_SHEET_REQUIRED';
  END IF;

  IF lower(translate(coalesce(v_binding.approved_sheet->>'class',''),'çğıöşü','cgiosu'))
       NOT IN ('bard','ozan','büyücü ozan')
     OR coalesce(v_binding.approved_sheet->>'level','') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_BARD_REQUIRED';
  END IF;
  v_level:=(v_binding.approved_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 2 AND 20 THEN
    RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_LEVEL_REQUIRED';
  END IF;
  v_die_faces:=gm_s02.bard_song_of_rest_die_faces_2014(v_level);

  SELECT * INTO v_existing
    FROM gm_s02.bard_song_of_rest_performances_2014
   WHERE room_id=v_room.id AND rest_request_id=p_rest_request_id
   FOR UPDATE;
  IF FOUND THEN
    IF v_existing.bard_member_id=v_member AND v_existing.request_id=p_request_id THEN
      RETURN jsonb_build_object('status','duplicate','receipt_id',v_existing.id,
        'result',jsonb_build_object('die',format('d%s',v_existing.die_faces),
          'bard_level',v_existing.bard_level,'rest_request_id',v_existing.rest_request_id));
    END IF;
    RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_ALREADY_PERFORMED';
  END IF;

  SELECT substring(m.content FROM char_length('[[GM_REST_V1:')+1
           FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb
    INTO v_request_data
    FROM public.dnd_messages m
   WHERE m.room_id=v_room.id AND m.kind='action'
     AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
     AND right(m.content,2)=']]'
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
          FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='request'
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
          FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'id'=p_rest_request_id
     AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
          FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requesterId'=m.player_id::text
   ORDER BY m.id DESC LIMIT 1;
  IF v_request_data IS NULL THEN
    RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_REQUEST_NOT_FOUND';
  END IF;
  IF v_request_data->>'kind'<>'short' THEN
    RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_SHORT_REST_ONLY';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.dnd_messages m
     WHERE m.room_id=v_room.id AND m.kind='action' AND right(m.content,2)=']]'
       AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='cancel'
       AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
            FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_rest_request_id
  ) THEN RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_REQUEST_CANCELLED'; END IF;

  SELECT count(*)::integer INTO v_missing
    FROM public.dnd_players p
   WHERE p.room_id=v_room.id AND p.role='player'
     AND p.id::text<>v_request_data->>'requesterId'
     AND NOT EXISTS (
       SELECT 1 FROM public.dnd_messages m
        WHERE m.room_id=v_room.id AND m.kind='action' AND m.player_id=p.id
          AND right(m.content,2)=']]'
          AND left(m.content,char_length('[[GM_REST_V1:'))='[[GM_REST_V1:'
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'action'='approve'
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'requestId'=p_rest_request_id
          AND substring(m.content FROM char_length('[[GM_REST_V1:')+1
               FOR char_length(m.content)-char_length('[[GM_REST_V1:')-2)::jsonb->>'playerId'=p.id::text
     );
  IF v_missing>0 THEN RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_NOT_UNANIMOUS'; END IF;

  IF EXISTS (
    SELECT 1 FROM gm_combat.encounters
     WHERE room_id=v_room.id AND status IN ('collecting_initiative','active','paused')
  ) THEN RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_COMBAT_ACTIVE'; END IF;

  IF EXISTS (
    SELECT 1 FROM gm_s02.character_rest_commits
     WHERE room_id=v_room.id AND rest_request_id=p_rest_request_id
  ) THEN RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_TOO_LATE'; END IF;

  INSERT INTO gm_s02.bard_song_of_rest_performances_2014(
    room_id,rest_request_id,bard_member_id,bard_level,die_faces,sheet_revision,request_id
  ) VALUES (
    v_room.id,p_rest_request_id,v_member,v_level,v_die_faces,v_binding.revision,p_request_id
  ) RETURNING id INTO v_performance_id;

  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',
    format('Şifa Ezgisi · Ozan %s. seviyede %s zarını çalıyor. Kısa dinlenmede Can Zarı harcayan müttefikler ek iyileşme kazanacak.',
      v_level,format('d%s',v_die_faces)),'party');

  RETURN jsonb_build_object('status','committed','receipt_id',v_performance_id,
    'result',jsonb_build_object('die',format('d%s',v_die_faces),
      'die_faces',v_die_faces,'bard_level',v_level,'rest_request_id',p_rest_request_id));
END;
$fn$;

ALTER FUNCTION public.s02_bard_song_of_rest_perform_v1(text,text,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_bard_song_of_rest_perform_v1(text,text,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_bard_song_of_rest_perform_v1(text,text,text,uuid) TO authenticated;

-- Add the performance to each participant's existing atomic Hit Die rest commit.
-- The additional die is rolled by PostgreSQL and HP remains capped at maximum.
DO $patch_bard_song_of_rest$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_anchor text := 'v_spent_count integer;';
BEGIN
  SELECT pg_get_functiondef(
    'public.s02_apply_class_feature_rest_v1(text,text,text)'::regprocedure
  ) INTO v_definition;

  IF position('v_song_die_faces integer;' IN v_definition)=0 THEN
    v_old:=v_anchor;
    v_new:=v_anchor||E'
  v_song_die_faces integer;
  v_song_roll integer;
  v_song_healing integer;
  v_song_performer uuid;
  v_song_result jsonb;';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_DECLARATION_ANCHOR_MISSING';
    END IF;
    v_definition:=replace(v_definition,v_old,v_new);
  END IF;

  v_old:='v_spent_hit_dice := v_spent_total_before + v_rest_count;';
  v_new:=v_old||E'
      IF v_rest_count>0 AND v_request_data->>''kind''=''short'' THEN
        SELECT bard_member_id,die_faces
          INTO v_song_performer,v_song_die_faces
          FROM gm_s02.bard_song_of_rest_performances_2014
         WHERE room_id=v_room.id AND rest_request_id=p_request_id
           AND performed_at>clock_timestamp()-interval ''24 hours''
         ORDER BY performed_at
         LIMIT 1;
        IF FOUND THEN
          v_song_roll:=1+floor(random()*v_song_die_faces)::integer;
          v_song_healing:=v_song_roll;
          v_healed:=v_healed+v_song_healing;
          v_song_result:=jsonb_build_object(
            ''performer_member_id'',v_song_performer,
            ''die_faces'',v_song_die_faces,
            ''roll'',v_song_roll,
            ''healing'',v_song_healing
          );
        END IF;
      END IF;';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_HEALING_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  v_rest_result := jsonb_build_object(';
  v_new:=E'  IF v_song_result IS NOT NULL THEN
    INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
    VALUES(v_room.id,v_room.turn_no,v_member,''roll'',
      format(''Şifa Ezgisi · %s · ek %s can puanı kazandı.'',
        format(''d%s'',v_song_die_faces),v_song_healing),''party'');
  END IF;
' || v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_RESULT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  INSERT INTO gm_s02.character_rest_commits(';
  v_new:='  v_rest_result:=v_rest_result||jsonb_build_object(''song_of_rest'',v_song_result);
' || v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_BARD_SONG_OF_REST_COMMIT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);

  EXECUTE v_definition;
END
$patch_bard_song_of_rest$;

COMMIT;
