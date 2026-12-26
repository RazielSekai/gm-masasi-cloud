-- Idempotent S-02 player chat writes used by the V5 Narrative Runtime bridge.
-- The browser retries the same request_id for both the S-02 chat row and V4/NE narrative turn.
BEGIN;

-- The canonical player chat message kind is a first-class message kind.
ALTER TABLE public.dnd_messages
  DROP CONSTRAINT IF EXISTS dnd_messages_kind_check;
ALTER TABLE public.dnd_messages
  ADD CONSTRAINT dnd_messages_kind_check
  CHECK (kind IN ('action','gm','roll','chat'));

CREATE TABLE IF NOT EXISTS gm_s02.chat_receipts (
  room_id uuid NOT NULL REFERENCES public.dnd_rooms(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.dnd_players(id) ON DELETE CASCADE,
  request_id uuid NOT NULL,
  content_hash text NOT NULL CHECK (content_hash ~ '^[a-f0-9]{64}$'),
  result jsonb NOT NULL CHECK (jsonb_typeof(result)='object'),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(room_id,member_id,request_id)
);

ALTER TABLE gm_s02.chat_receipts OWNER TO postgres;
ALTER TABLE gm_s02.chat_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_s02.chat_receipts FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.s02_chat_v2(
  p_code text,
  p_invite text,
  p_request_id uuid,
  p_content text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog','public','gm_s02'
AS $function$
DECLARE
  v_room public.dnd_rooms;
  v_member uuid;
  v_content text;
  v_content_hash text;
  v_existing_hash text;
  v_existing_result jsonb;
  v_result jsonb;
BEGIN
  IF p_request_id IS NULL THEN
    RAISE EXCEPTION 'S02_CHAT_REQUEST_ID_REQUIRED';
  END IF;

  v_content:=btrim(coalesce(p_content,''));
  IF v_content='' OR char_length(v_content)>1800 THEN
    RAISE EXCEPTION 'S02_CHAT_CONTENT_INVALID';
  END IF;

  v_room:=gm_s02.room(p_code);
  IF v_room.invite_key IS DISTINCT FROM btrim(coalesce(p_invite,'')) THEN
    RAISE EXCEPTION 'Oda doğrulanamadı.';
  END IF;
  v_member:=gm_s02.member(v_room.id);
  v_content_hash:=encode(sha256(convert_to(v_content,'UTF8')),'hex');

  PERFORM pg_advisory_xact_lock(hashtextextended(
    v_room.id::text||':'||v_member::text||':'||p_request_id::text,0
  ));

  SELECT content_hash,result
    INTO v_existing_hash,v_existing_result
    FROM gm_s02.chat_receipts
   WHERE room_id=v_room.id
     AND member_id=v_member
     AND request_id=p_request_id
   FOR UPDATE;

  IF FOUND THEN
    IF v_existing_hash IS DISTINCT FROM v_content_hash THEN
      RAISE EXCEPTION 'S02_CHAT_REQUEST_DIGEST_CONFLICT';
    END IF;
    RETURN v_existing_result||jsonb_build_object('idempotent_replay',true);
  END IF;

  -- Reuse the canonical S-02 chat implementation; the receipt and message
  -- insertion share this transaction and therefore commit or roll back together.
  v_result:=public.dnd_submit_chat(p_code,p_invite,v_member,v_content);
  IF jsonb_typeof(v_result) IS DISTINCT FROM 'object' OR v_result->>'ok'<>'true' THEN
    RAISE EXCEPTION 'S02_CHAT_CANONICAL_WRITE_NOT_CONFIRMED';
  END IF;

  INSERT INTO gm_s02.chat_receipts(
    room_id,member_id,request_id,content_hash,result
  ) VALUES(
    v_room.id,v_member,p_request_id,v_content_hash,v_result
  );

  RETURN v_result||jsonb_build_object('idempotent_replay',false);
END;
$function$;

ALTER FUNCTION public.s02_chat_v2(text,text,uuid,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.s02_chat_v2(text,text,uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_chat_v2(text,text,uuid,text) TO authenticated;

COMMIT;
