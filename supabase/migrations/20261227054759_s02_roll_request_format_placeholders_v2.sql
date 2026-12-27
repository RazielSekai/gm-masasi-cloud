-- Live rollout parity: PostgreSQL format() supports %s, not %d.
-- The function is captured from the current deployed RPC to preserve its
-- marker validation, current approval gate, idempotency and S-02 roll receipt flow.
BEGIN;

CREATE OR REPLACE FUNCTION public.s02_roll_gm_request(p_code text, p_invite text, p_ability text, p_request_kind text DEFAULT 'check'::text, p_marker_index integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare
  v_room public.dnd_rooms%rowtype;
  v_member uuid;
  v_gm_message public.dnd_messages%rowtype;
  v_binding gm_s02.bindings%rowtype;
  v_match text[];
  v_ordinality bigint;
  v_marker_index integer := -1;
  v_marker_text text;
  v_target uuid;
  v_ability text;
  v_dc integer;
  v_kind text;
  v_skill text;
  v_player_count integer;
  v_existing jsonb;
  v_action_id uuid;
  v_permit_id uuid;
  v_permit_content text;
  v_roll jsonb;
  v_result jsonb;
  v_output jsonb;
  v_rolls_text text;
  v_ability_label text;
  v_kind_label text;
  v_modifier integer;
  v_log_text text;
  v_request_index integer;
begin
  if p_request_kind is null or p_request_kind not in ('check','initiative') then
    raise exception 'GM zar isteği türü geçersiz';
  end if;
  if p_ability is null or p_ability not in ('str','dex','con','int','wis','cha') then
    raise exception 'Özellik kodu geçersiz';
  end if;

  select * into v_room
    from public.dnd_rooms
   where room_code = upper(trim(p_code))
     and invite_key = trim(p_invite)
   for share;
  if v_room.id is null then
    raise exception 'Oda veya davet anahtarı doğrulanamadı';
  end if;

  -- Üye kimliği istemciden alınmaz; S-02 oturumundan sunucuda türetilir.
  v_member := gm_s02.member(v_room.id);

  select count(*) into v_player_count
    from public.dnd_players
   where room_id = v_room.id and role = 'player';

  -- Yalnızca en son GM yanıtı geçerli istek kaynağıdır. GM yanıtı,
  -- gm_key denetimli dnd_publish_gm_reply_v2 yolu ile saklanmıştır.
  select * into v_gm_message
    from public.dnd_messages
   where room_id = v_room.id and kind = 'gm'
   order by id desc
   limit 1
   for update;
  if v_gm_message.id is null or v_gm_message.turn_no <> v_room.turn_no - 1 then
    raise exception 'Güncel GM zar isteği bulunamadı';
  end if;

  if p_request_kind = 'check' then
    -- UUID zorunludur çok oyunculu odalarda. Tek oyunculu eski aktarım işaretleri
    -- geriye dönük uyumluluk için kabul edilir.
    for v_match, v_ordinality in
      select captures, ordinality
        from regexp_matches(
          v_gm_message.content,
          '\[\[ZAR_ISTEGI:(([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}):)?(str|dex|con|int|wis|cha):([0-9]{1,2}):(kurtarma|kontrol)(:(acrobatics|animal_handling|arcana|athletics|deception|history|insight|intimidation|investigation|medicine|nature|perception|performance|persuasion|religion|sleight_of_hand|stealth|survival))?\]\]',
          'gi'
        ) with ordinality as x(captures, ordinality)
       order by ordinality
    loop
      v_target := nullif(v_match[2], '')::uuid;
      v_ability := lower(v_match[3]);
      v_dc := v_match[4]::integer;
      v_kind := lower(v_match[5]);
      v_skill := nullif(lower(v_match[7]), '');
      if v_target is null and v_player_count <> 1 then
        continue;
      end if;
      if v_target is not null and v_target <> v_member then
        continue;
      end if;
      if v_ability <> p_ability then
        continue;
      end if;
      if p_marker_index is not null and (v_ordinality - 1)::integer <> p_marker_index then
        continue;
      end if;
      if v_dc not between 1 and 99 then
        continue;
      end if;
      if v_skill is not null and not (
        (v_ability='str' and v_skill='athletics') or
        (v_ability='dex' and v_skill in ('acrobatics','sleight_of_hand','stealth')) or
        (v_ability='int' and v_skill in ('arcana','history','investigation','nature','religion')) or
        (v_ability='wis' and v_skill in ('animal_handling','insight','medicine','perception','survival')) or
        (v_ability='cha' and v_skill in ('deception','intimidation','performance','persuasion'))
      ) then
        continue;
      end if;
      if v_kind='kurtarma' and v_skill is not null then
        continue;
      end if;
      v_marker_index := (v_ordinality - 1)::integer;
      v_marker_text := format('ZAR_ISTEGI|%s|%s|%s|%s|%s', coalesce(v_target::text,'single-player'), v_ability, v_dc, v_kind, coalesce(v_skill,''));
      exit;
    end loop;

    -- Tek oyunculu eski GM anlatısında açıkça yazılmış Gözdağı + DC isteğini
    -- geriye dönük tanı. Bu kestirme çok oyunculu odalarda hiçbir zaman çalışmaz.
    if v_marker_index < 0
       and v_player_count = 1
       and p_ability = 'cha'
       and (p_marker_index is null or p_marker_index = 0) then
      v_match := regexp_match(
        v_gm_message.content,
        'Karizma[[:space:]]*\([[:space:]]*Gözdağı[[:space:]]*\)[[:space:]]*kontrolü[[:space:]]+gerekiyor:[[:space:]]*d20[[:space:]]*[+-][[:space:]]*[0-9]+[[:space:]]*,[[:space:]]*DC[[:space:]]*([0-9]{1,2})',
        'i'
      );
      if v_match is not null then
        v_marker_index := 0;
        v_ability := 'cha';
        v_dc := v_match[1]::integer;
        v_kind := 'kontrol';
        v_skill := 'intimidation';
        v_target := null;
        v_marker_text := format('LEGACY_TEXT|cha|%s|kontrol|intimidation', v_dc);
      end if;
    end if;

    if v_marker_index < 0 then
      raise exception 'Bu oyuncu ve özellik için geçerli bir GM zar isteği bulunamadı';
    end if;
  else
    v_ability := 'dex';
    if p_ability <> 'dex' then
      raise exception 'İnisiyatif için Çeviklik seçilmelidir';
    end if;
    for v_match, v_ordinality in
      select captures, ordinality
        from regexp_matches(
          v_gm_message.content,
          '\[\[INISIYATIF_ISTEGI:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\]\]',
          'gi'
        ) with ordinality as x(captures, ordinality)
       order by ordinality
    loop
      v_target := v_match[1]::uuid;
      if v_target = v_member then
        v_marker_index := (v_ordinality - 1)::integer;
        v_marker_text := format('INISIYATIF_ISTEGI|%s', v_target::text);
        v_dc := null;
        v_kind := 'initiative';
        v_skill := null;
        exit;
      end if;
    end loop;
    if v_marker_index < 0 then
      raise exception 'Bu oyuncu için güncel GM inisiyatif isteği bulunamadı';
    end if;
  end if;

  -- Aynı GM isteği ikinci kez tıklanır veya ağ isteği yinelenirse yeni zar atma.
  select rpc_result into v_existing
    from gm_s02.roll_requests
   where room_id=v_room.id and member_id=v_member
     and gm_message_id=v_gm_message.id
     and request_kind=p_request_kind
     and marker_index=v_marker_index
   for update;
  if found then
    return v_existing;
  end if;

  -- S-02'nin tek seferlik karakter onayı ve revision kilidi korunur.
  select * into v_binding
    from gm_s02.bindings
   where room_id=v_room.id and member_id=v_member
   for update;
  if not found or v_binding.approved_sheet is null
     or v_binding.approved_revision is distinct from v_binding.revision then
    raise exception 'Karakter için güncel Oyun Yöneticisi onayı gerekli';
  end if;

  v_action_id := gen_random_uuid();
  v_permit_content := format('GM_REQUEST:%s:%s:%s:%s:%s',
    v_gm_message.id, p_request_kind, v_marker_index, v_member, v_marker_text);
  v_permit_id := gen_random_uuid();

  insert into gm_s02.permits(
    id, room_id, member_id, action_id, turn_no, ability, skill, mode,
    expires_at, content_hash, sheet_revision
  ) values (
    v_permit_id, v_room.id, v_member, v_action_id, v_room.turn_no,
    v_ability, v_skill, 'normal', now()+interval '5 minutes',
    encode(sha256(convert_to(trim(v_permit_content),'UTF8')),'hex'),
    v_binding.revision
  );

  -- Var olan S-02 zar çekirdeği; zar, bonus, beceri derecesi ve makbuz doğrulaması
  -- yeniden kullanılmaktadır. Oyuncu bu izin verisini hiçbir zaman almaz.
  v_roll := public.s02_roll_v2(p_code, v_permit_id, v_permit_content);
  v_result := v_roll->'result';
  v_modifier := coalesce((v_result->>'modifier')::integer,0);
  select string_agg(value, ', ' order by ordinality)
    into v_rolls_text
    from jsonb_array_elements_text(coalesce(v_result->'dice','[]'::jsonb)) with ordinality as d(value,ordinality);
  v_rolls_text := coalesce(v_rolls_text,'—');

  v_ability_label := case v_ability
    when 'str' then 'Güç' when 'dex' then 'Çeviklik' when 'con' then 'Dayanıklılık'
    when 'int' then 'Zekâ' when 'wis' then 'Bilgelik' when 'cha' then 'Karizma' else v_ability end;
  v_kind_label := case v_kind when 'kurtarma' then 'kurtarma atışı' when 'kontrol' then 'yetenek kontrolü' else 'inisiyatif' end;

  if p_request_kind='initiative' then
    v_log_text := format('İnisiyatif · D20 [%s] %s%s = %s',
      v_rolls_text, case when v_modifier>=0 then '+' else '−' end,
      abs(v_modifier), v_result->>'total');
  else
    v_log_text := format('GM zar isteği · %s %s · D20 [%s] %s%s = %s · ZN %s · %s',
      v_ability_label, v_kind_label, v_rolls_text,
      case when v_modifier>=0 then '+' else '−' end, abs(v_modifier),
      v_result->>'total', v_dc,
      case when (v_result->>'total')::integer >= v_dc then 'BAŞARILI' else 'BAŞARISIZ' end);
  end if;

  insert into public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  values(v_room.id,v_room.turn_no,v_member,'roll',v_log_text,'party');

  -- Bu makbuz yalnızca GM'nin istediği kontrol için kullanıldı; sonraki hamleyi kilitlemez.
  update gm_s02.receipts set consumed_at=now()
   where permit_id=v_permit_id and consumed_at is null;

  v_result := v_result || jsonb_build_object(
    'dc',v_dc,'request_kind',p_request_kind,'roll_message',v_log_text
  );
  v_output := v_roll || jsonb_build_object(
    'result',v_result,'request_kind',p_request_kind,
    'gm_message_id',v_gm_message.id,'marker_index',v_marker_index
  );

  insert into gm_s02.roll_requests(
    room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result
  ) values (
    v_room.id,v_member,v_gm_message.id,p_request_kind,v_marker_index,v_permit_id,v_output
  );

  return v_output;
end;
$function$;

REVOKE ALL ON FUNCTION public.s02_roll_gm_request(text,text,text,text,integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_request(text,text,text,text,integer) TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
