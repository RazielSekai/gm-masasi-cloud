-- =====================================================================================
-- GM MASASI A16.16 — room_combatants_v1 DOĞRULAMA BETİĞİ  (PROPOSED)
--
--   *** YALNIZCA TEK KULLANIMLIK SCRATCH POSTGRES İÇİN. CANLI SUPABASE'DE ÇALIŞTIRMAYIN. ***
--
-- DURUM: Bu betik bu teslimatta ÇALIŞTIRILMADI (ortamda Postgres yoktu). Mantığı, JS referans modeli
--        (tests/helpers/memory-room-backend.js) ile aynı senaryoları SQL'de sınar.
--
-- ÖN KOŞUL:
--   1) Önce migration dosyası bir scratch veritabanına uygulanmış olmalı:
--        - GUARD bloğu bilinçli olarak kaldırılmış kopya ile (canlı dosyayı DEĞİŞTİRMEDEN),
--        - public.dnd_room_combatants.room_id → dnd_rooms FK'si olmadan (scratch'ta dnd_rooms yok).
--   2) Bu betik oda/üye/GM çözümlemesini TEST YER TUTUCULARIYLA değiştirir (aynı transaction içinde;
--      sonunda ROLLBACK ile geri alınır). Böylece RPC mantığı gerçek oda şemasından bağımsız sınanır.
--      Gerçek oda/üye/GM doğrulamasının doğruluğu AYRI olarak [DOĞRULA-2/3] ile kapatılmalıdır.
--
-- Çalıştırma:  psql "$SCRATCH_DB_URL" -v ON_ERROR_STOP=1 -f verify_room_combatants_v1.sql
-- Başarı: son satırda "A16.16 VERIFY: TUM KONTROLLER GECTI" notice'ı; hata varsa exception ile durur.
-- =====================================================================================
\set ON_ERROR_STOP on
begin;

-- ---- Bölüm 1: SÖZLEŞME ENVANTERİ (salt okunur; çıktıyı [DOĞRULA-1..5] için inceleyin) ----------
\echo '--- [DOGRULA-1] dnd_rooms / dnd_players sütunları'
select table_name, column_name, data_type from information_schema.columns
 where table_schema = 'public' and table_name in ('dnd_rooms', 'dnd_players') order by table_name, ordinal_position;
\echo '--- [DOGRULA-4] mevcut dnd_* RPC imzaları, SECURITY DEFINER durumu ve anon EXECUTE yetkisi'
select p.proname, pg_get_function_identity_arguments(p.oid) as args, p.prosecdef as security_definer,
       has_function_privilege('anon', p.oid, 'execute') as anon_exec, has_function_privilege('authenticated', p.oid, 'execute') as auth_exec
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'dnd\_%' order by 1;
\echo '--- [DOGRULA-3] yeni tablolarda RLS ve politika durumu'
select c.relname, c.relrowsecurity as rls_enabled, (select count(*) from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname) as policy_count
  from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relname like 'dnd\_room\_combatant%' order by 1;

-- ---- Bölüm 2: TEST YER TUTUCULARI (scratch, transaction içinde) --------------------------------
create or replace function dnd_internal.room_id_for_member_v1(p_room_code text, p_invite_key text, p_member_id uuid)
returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $fn$
begin
  if p_room_code = 'ROOMA' and p_invite_key = 'inv-A' and p_member_id in ('11111111-1111-4111-8111-111111111111', '22222222-2222-4222-8222-222222222222') then return 'aaaaaaaa-0000-4000-8000-00000000000a'::uuid; end if;
  if p_room_code = 'ROOMB' and p_invite_key = 'inv-B' and p_member_id = '33333333-3333-4333-8333-333333333333' then return 'bbbbbbbb-0000-4000-8000-00000000000b'::uuid; end if;
  return null;
end $fn$;
create or replace function dnd_internal.room_id_for_gm_v1(p_room_code text, p_gm_key text)
returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $fn$
begin
  if p_room_code = 'ROOMA' and p_gm_key = 'gm-A' then return 'aaaaaaaa-0000-4000-8000-00000000000a'::uuid; end if;
  if p_room_code = 'ROOMB' and p_gm_key = 'gm-B' then return 'bbbbbbbb-0000-4000-8000-00000000000b'::uuid; end if;
  return null;
end $fn$;

-- ---- Bölüm 3: DAVRANIŞ KONTROLLERİ ---------------------------------------------------------------
do $verify$
declare
  A constant text := 'ROOMA'; B constant text := 'ROOMB';
  PA constant uuid := '11111111-1111-4111-8111-111111111111'; PB constant uuid := '22222222-2222-4222-8222-222222222222';
  rec jsonb; r jsonb; cur jsonb; nxt jsonb; ev jsonb; raised boolean;
begin
  rec := $json${
    "schemaVersion":1,"actorId":"npc:orc-raider-01","name":"Ork Akinci 1","entityKind":"monster","disposition":"hostile","awareOfParty":true,
    "statBlock":{"armorClass":13,"hitPoints":{"current":15,"maximum":15,"temporary":0},"abilityScores":{"str":16,"dex":12,"con":16,"int":7,"wis":11,"cha":10},"savingThrowBonuses":{},"speed":{"walk":30}},
    "defenses":{"damageResistances":[],"damageImmunities":[],"damageVulnerabilities":[],"conditionImmunities":[]},
    "conditions":[],"activeEffects":[],"resources":[],
    "lifecycle":{"state":"active","zeroHpPolicy":"manual","removedAtGameTimeSeconds":null},
    "metadata":{"loreNpcKey":null,"sourceBook":null,"sourcePage":null,"notes":"","createdByMemberId":null,"updatedByMemberId":null},"revision":0}$json$::jsonb;

  -- V1 yetkisiz kullanım: yanlış GM anahtarı / üye anahtarıyla upsert / başka oda
  raised := false; begin perform public.dnd_upsert_room_combatant_v1(A, 'yanlis', rec, null); exception when sqlstate '42501' then raised := true; end;
  if not raised then raise exception 'V1 FAIL: yanlis GM anahtari kabul edildi'; end if;
  raised := false; begin perform public.dnd_get_room_combatants_v1(A, 'inv-B', PA); exception when sqlstate '42501' then raised := true; end;
  if not raised then raise exception 'V1 FAIL: baska odanin davet anahtari kabul edildi'; end if;

  -- V2 GM ekler (revizyon 0); aynı actorId ikinci kez reddedilir; başka odada çakışmaz
  r := public.dnd_upsert_room_combatant_v1(A, 'gm-A', rec, null);
  if r->>'status' <> 'saved' or (r->>'revision')::int <> 0 then raise exception 'V2 FAIL: ekleme %', r; end if;
  r := public.dnd_upsert_room_combatant_v1(A, 'gm-A', rec, null);
  if r->>'code' <> 'actor_exists' then raise exception 'V2 FAIL: yinelenen actorId reddedilmedi %', r; end if;
  r := public.dnd_upsert_room_combatant_v1(B, 'gm-B', rec, null);
  if r->>'status' <> 'saved' then raise exception 'V2 FAIL: baska odada ayni actorId cakisti %', r; end if;

  -- V3 geçersiz kayıt reddedilir (actorId biçimi, tanımsız alan, current > maximum)
  r := public.dnd_upsert_room_combatant_v1(A, 'gm-A', jsonb_set(rec, '{actorId}', '"orc-yok-onek"'), null);
  if r->>'code' <> 'invalid_combatant' then raise exception 'V3 FAIL: gecersiz actorId kabul edildi %', r; end if;
  r := public.dnd_upsert_room_combatant_v1(A, 'gm-A', rec || '{"initiativeTotal": 12}'::jsonb, 1);
  if r->>'code' <> 'invalid_combatant' then raise exception 'V3 FAIL: initiative alani kabul edildi %', r; end if;
  r := public.dnd_upsert_room_combatant_v1(A, 'gm-A', jsonb_set(rec, '{statBlock,hitPoints,current}', '16'), 1);
  if r->>'code' <> 'invalid_combatant' then raise exception 'V3 FAIL: current>maximum kabul edildi %', r; end if;

  -- V4 üye olayı: hasar uygula (eventId, revizyon 0 → 1); yanıt revizyon ve ledger
  cur := public.dnd_get_room_combatants_v1(A, 'inv-A', PA)->'combatants'->0;
  nxt := jsonb_set(cur, '{statBlock,hitPoints,current}', '11');
  ev  := jsonb_build_object('schemaVersion',1,'eventId','verify-evt-0001','eventType','damage','roomCode',A,'targetActorId','npc:orc-raider-01',
           'source', jsonb_build_object('actorId', PA::text,'name','Test','itemInstanceId',null,'effectId',null),'occurredAtGameTimeSeconds',420,'turnId','t','round',2,
           'payload', jsonb_build_object('amount',4,'damageType','slashing'), 'actionRunId','verify-run-1');
  r := public.dnd_apply_room_combatant_event_v1(A, ev, nxt, 0, 'inv-A', PA, null, '{"notices":["ok"]}'::jsonb);
  if r->>'status' <> 'applied' or (r->>'revision')::int <> 1 or (r#>>'{combatant,statBlock,hitPoints,current}')::int <> 11 then raise exception 'V4 FAIL: hasar uygulanmadi %', r; end if;

  -- V5 aynı eventId ikinci kez: etki YOK, önceki sonuç döner; aynı actionRunId + farklı eventId de engellenir
  r := public.dnd_apply_room_combatant_event_v1(A, ev, nxt, 1, 'inv-A', PA, null, '{}'::jsonb);
  if r->>'status' <> 'already_applied' or (r#>>'{combatant,statBlock,hitPoints,current}')::int <> 11 then raise exception 'V5 FAIL: tekrar uygulandi %', r; end if;
  r := public.dnd_apply_room_combatant_event_v1(A, jsonb_set(ev, '{eventId}', '"verify-evt-0002"'), jsonb_set(cur, '{statBlock,hitPoints,current}', '7'), 1, 'inv-A', PA, null, '{}'::jsonb);
  if r->>'code' <> 'already_applied_action' then raise exception 'V5 FAIL: ayni actionRunId engellenmedi %', r; end if;

  -- V5b PROBE (p_next_combatant NULL): tekrar → already_applied; yeni olay → not_applied ve HİÇBİR yazma yok
  r := public.dnd_apply_room_combatant_event_v1(A, ev, null, 1, 'inv-A', PA, null, '{}'::jsonb);
  if r->>'status' <> 'already_applied' then raise exception 'V5b FAIL: probe tekrar olayini bulamadi %', r; end if;
  r := public.dnd_apply_room_combatant_event_v1(A, jsonb_set(jsonb_set(ev, '{eventId}', '"verify-evt-probe1"'), '{actionRunId}', '"verify-run-probe"'), null, 1, 'inv-A', PA, null, '{}'::jsonb);
  if r->>'status' <> 'not_applied' or exists (select 1 from public.dnd_room_combatant_events where event_id = 'verify-evt-probe1') then raise exception 'V5b FAIL: probe yazma yapti veya yanlis durum %', r; end if;

  -- V6 eski revizyon reddedilir, durum değişmez
  r := public.dnd_apply_room_combatant_event_v1(A, jsonb_set(jsonb_set(ev, '{eventId}', '"verify-evt-0003"'), '{actionRunId}', '"verify-run-2"'), jsonb_set(cur, '{statBlock,hitPoints,current}', '1'), 0, 'inv-A', PA, null, '{}'::jsonb);
  if r->>'status' <> 'stale_revision' then raise exception 'V6 FAIL: eski revizyon kabul edildi %', r; end if;

  -- V7 üye statik alan değiştiremez; Can yönü tutarlılığı; GM-only olay türü; kaynak uyuşmazlığı
  cur := public.dnd_get_room_combatants_v1(A, 'inv-A', PA)->'combatants'->0;
  r := public.dnd_apply_room_combatant_event_v1(A, jsonb_set(jsonb_set(ev, '{eventId}', '"verify-evt-0004"'), '{actionRunId}', '"verify-run-3"'), jsonb_set(jsonb_set(cur, '{statBlock,armorClass}', '30'), '{statBlock,hitPoints,current}', '5'), 1, 'inv-A', PA, null, '{}'::jsonb);
  if r->>'code' <> 'static_fields_changed' then raise exception 'V7 FAIL: statik alan degisti %', r; end if;
  r := public.dnd_apply_room_combatant_event_v1(A, jsonb_set(jsonb_set(ev, '{eventId}', '"verify-evt-0005"'), '{actionRunId}', '"verify-run-4"'), jsonb_set(cur, '{statBlock,hitPoints,current}', '15'), 1, 'inv-A', PA, null, '{}'::jsonb);
  if r->>'code' <> 'delta_inconsistent' then raise exception 'V7 FAIL: hasar olayiyla iyilesme %', r; end if;
  r := public.dnd_apply_room_combatant_event_v1(A, jsonb_build_object('schemaVersion',1,'eventId','verify-evt-0006','eventType','turn_ended','roomCode',A,'targetActorId','npc:orc-raider-01',
         'source', jsonb_build_object('actorId', PA::text,'name','t','itemInstanceId',null,'effectId',null),'occurredAtGameTimeSeconds',430,'turnId','t','round',2,'payload', jsonb_build_object('actorId', PA::text)), cur, 1, 'inv-A', PA, null, '{}'::jsonb);
  if r->>'code' <> 'event_not_allowed' then raise exception 'V7 FAIL: uye GM-only olay gonderdi %', r; end if;
  r := public.dnd_apply_room_combatant_event_v1(A, jsonb_set(jsonb_set(ev, '{eventId}', '"verify-evt-0007"'), '{actionRunId}', '"verify-run-5"'), jsonb_set(cur, '{statBlock,hitPoints,current}', '5'), 1, 'inv-A', PB, null, '{}'::jsonb);
  if r->>'code' <> 'source_mismatch' then raise exception 'V7 FAIL: baska uye adina olay %', r; end if;
  -- V8 başka odanın kodu + bu odanın davet anahtarı: yetkisiz (42501) olmalı
  raised := false;
  begin
    perform public.dnd_apply_room_combatant_event_v1(B, jsonb_set(jsonb_set(ev, '{eventId}', '"verify-evt-0008"'), '{roomCode}', to_jsonb(B)), cur, 1, 'inv-A', PA, null, '{}'::jsonb);
  exception when sqlstate '42501' then raised := true;
  end;
  if not raised then raise exception 'V8 FAIL: baska oda + bu odanin anahtari kabul edildi'; end if;
  raise notice 'A16.16 VERIFY: V1..V8 GECTI';
end
$verify$;

-- ---- Bölüm 4: ATOMİKLİK — ledger ve kayıt birlikte; hata yolu ---------------------------------
do $atomic$
declare
  A constant text := 'ROOMA'; PA constant uuid := '11111111-1111-4111-8111-111111111111';
  cur jsonb; ev jsonb; r jsonb; before_rows int; after_rows int; raised boolean := false;
begin
  cur := public.dnd_get_room_combatants_v1(A, 'inv-A', PA)->'combatants'->0;
  select count(*) into before_rows from public.dnd_room_combatant_events;
  ev := jsonb_build_object('schemaVersion',1,'eventId','verify-evt-atomic1','eventType','damage','roomCode',A,'targetActorId','npc:orc-raider-01',
          'source', jsonb_build_object('actorId', PA::text,'name','t','itemInstanceId',null,'effectId',null),'occurredAtGameTimeSeconds',440,'turnId','t','round',2,
          'payload', jsonb_build_object('amount',1,'damageType','fire'));
  -- p_result nesne değil → fonksiyon HİÇBİR yazma yapmadan reddeder (ledger + kayıt birlikte yazılır ya da hiç)
  r := public.dnd_apply_room_combatant_event_v1(A, ev, jsonb_set(cur, '{statBlock,hitPoints,current}', '10'), (cur->>'revision')::int, 'inv-A', PA, null, '"nesne-degil"'::jsonb);
  select count(*) into after_rows from public.dnd_room_combatant_events;
  if r->>'code' <> 'invalid_result' or before_rows <> after_rows then raise exception 'ATOMIC FAIL: kismi yazma % % %', r, before_rows, after_rows; end if;
  if (public.dnd_get_room_combatants_v1(A, 'inv-A', PA)->'combatants'->0#>>'{statBlock,hitPoints,current}')::int <> (cur#>>'{statBlock,hitPoints,current}')::int then
    raise exception 'ATOMIC FAIL: kayit degisti'; end if;
  raise notice 'A16.16 VERIFY: TUM KONTROLLER GECTI';
end
$atomic$;

-- Hiçbir şey kalıcı olmasın:
rollback;
