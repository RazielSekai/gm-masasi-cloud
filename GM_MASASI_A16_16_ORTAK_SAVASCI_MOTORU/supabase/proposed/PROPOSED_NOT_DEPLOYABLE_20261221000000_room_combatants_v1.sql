-- =====================================================================================
-- GM MASASI A16.16 — ORTAK SAVAŞÇI MOTORU: ÖNERİLEN VERİTABANI MIGRATION'I (v1)
--
--   *** PROPOSED / NOT DEPLOYABLE UNTIL DB CONTRACT VERIFIED ***
--
-- DURUM: Bu dosya CANLI VERİTABANINDA ÇALIŞTIRILMAMIŞTIR ve ÇALIŞTIRILAMAZ (aşağıdaki GUARD
--        bloğu ilk komutta bilerek hata verir). Gerçek Supabase SQL dosyaları teslim paketinde
--        YOKTU; yalnızca A16.15 istemcisinin RPC çağrı biçimleri incelenebildi.
--
-- DOĞRULANMAMIŞ VARSAYIMLAR (hepsi [DOĞRULA-n] ile işaretli; kapatılmadan GUARD kaldırılmaz):
--   [DOĞRULA-1] dnd_rooms tablosunun adı, birincil anahtar adı/tipi (burada room_id uuid varsayıldı).
--               İstemci yalnızca dnd_create_room çıktısında "room_id" alanını görüyor; tipi bilinmiyor.
--   [DOĞRULA-2] Oda koduna (p_room_code) + davet anahtarına (p_invite_key) + üye kimliğine (p_member_id)
--               dayalı mevcut üyelik doğrulaması (A16.15'te dnd_roll_dice, dnd_save_character_v3,
--               dnd_update_quick_stats bu üçlüyle; dnd_get_snapshot yalnızca kod+davet anahtarıyla çağrılıyor).
--               Anahtarların düz metin mi özet (hash) mi
--               saklandığı bilinmiyor → dnd_internal.room_id_for_member_v1 YER TUTUCUSU her çağrıda
--               HATA VERİR (fail-closed).
--   [DOĞRULA-3] GM anahtarı doğrulaması (p_room_code + p_gm_key; A16.15'te dnd_grant_test_xp ve
--               dnd_apply_gm_update_v1/v2/v3) → dnd_internal.room_id_for_gm_v1 YER TUTUCUSU hata verir.
--               Ayrıca SECURITY DEFINER fonksiyon sahibinin RLS'i atlayabildiği (ör. postgres) varsayıldı.
--   [DOĞRULA-4] Mevcut dnd_* RPC'lerinin hangi rollere (anon/authenticated) EXECUTE verildiği.
--               Burada istemci anon anahtarıyla çağırdığı için anon+authenticated varsayıldı.
--   [DOĞRULA-5] "roller" modeli: oda sahibi (GM anahtarı) ve üye (davet anahtarı) dışında rol yok varsayıldı.
--
-- KAPSAM: Yalnızca YENİ nesneler (eklemeli). Mevcut tablolar, fonksiyonlar, politikalar DEĞİŞTİRİLMEZ.
--         dnd_rooms, dnd_players.character, gm_memory ve savaş durumuna YAZILMAZ.
-- GERİ ALMA: bkz. PROPOSED_NOT_DEPLOYABLE_20261221000000_room_combatants_v1.rollback.sql
-- =====================================================================================

-- >>> GUARD (DB sözleşmesi doğrulanıp [DOĞRULA-1..5] kapatılınca bu blok bilinçli olarak KALDIRILIR) <<<
do $guard$
begin
  raise exception 'PROPOSED / NOT DEPLOYABLE UNTIL DB CONTRACT VERIFIED (GM Masasi A16.16 room_combatants_v1). Bkz. dosya basligi [DOGRULA-1..5].'
    using errcode = 'P0001';
end
$guard$;

begin;

-- -------------------------------------------------------------------------------------
-- 1) Dahili yardımcı şema (PostgREST ile dışarı AÇILMAZ; anon/authenticated erişemez)
-- -------------------------------------------------------------------------------------
create schema if not exists dnd_internal;
revoke all on schema dnd_internal from public, anon, authenticated;

-- -------------------------------------------------------------------------------------
-- 2) Tablolar (doğrudan erişim YOK; yalnızca SECURITY DEFINER RPC'ler)
-- -------------------------------------------------------------------------------------
create table if not exists public.dnd_room_combatants (
  room_id     uuid        not null,                       -- [DOĞRULA-1] dnd_rooms PK tipi
  actor_id    text        not null,
  record      jsonb       not null,                       -- combatant.v1 kaydı (revision ALANI OLMADAN)
  revision    integer     not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  constraint dnd_room_combatants_pk primary key (room_id, actor_id),
  constraint dnd_room_combatants_actor_id_chk check (actor_id ~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$'),
  constraint dnd_room_combatants_record_chk check (
    jsonb_typeof(record) = 'object' and record->>'actorId' = actor_id and not jsonb_exists(record, 'revision') and octet_length(record::text) <= 262144),
  constraint dnd_room_combatants_revision_chk check (revision >= 0)
);
-- [DOĞRULA-1] gerçek dnd_rooms PK'si doğrulanınca açılacak:
-- alter table public.dnd_room_combatants add constraint dnd_room_combatants_room_fk
--   foreign key (room_id) references public.dnd_rooms (id) on delete cascade;

create table if not exists public.dnd_room_combatant_events (
  room_id                      uuid        not null,
  event_id                     text        not null,
  actor_id                     text        not null,
  event_type                   text        not null,
  applied_by                   text        not null,
  applied_at_game_time_seconds integer     not null default 0,
  result                       jsonb       not null default '{}'::jsonb,
  created_at                   timestamptz not null default now(),
  constraint dnd_room_combatant_events_pk primary key (room_id, event_id),
  constraint dnd_room_combatant_events_target_fk foreign key (room_id, actor_id)
    references public.dnd_room_combatants (room_id, actor_id) on delete cascade,
  constraint dnd_room_combatant_events_id_chk check (char_length(event_id) between 8 and 140),
  constraint dnd_room_combatant_events_by_chk check (applied_by in ('member', 'gm')),
  constraint dnd_room_combatant_events_result_chk check (jsonb_typeof(result) = 'object' and octet_length(result::text) <= 65536)
);

create table if not exists public.dnd_room_combatant_event_keys (
  room_id    uuid not null,
  dedupe_key text not null,
  event_id   text not null,
  constraint dnd_room_combatant_event_keys_pk primary key (room_id, dedupe_key),
  constraint dnd_room_combatant_event_keys_event_fk foreign key (room_id, event_id)
    references public.dnd_room_combatant_events (room_id, event_id) on delete cascade,
  constraint dnd_room_combatant_event_keys_len_chk check (char_length(dedupe_key) between 1 and 400)
);

alter table public.dnd_room_combatants         enable row level security;
alter table public.dnd_room_combatant_events    enable row level security;
alter table public.dnd_room_combatant_event_keys enable row level security;
-- POLİTİKA TANIMLANMAZ: RLS açık + politika yok = anon/authenticated doğrudan okuyamaz/yazamaz.
revoke all on table public.dnd_room_combatants          from public, anon, authenticated;
revoke all on table public.dnd_room_combatant_events     from public, anon, authenticated;
revoke all on table public.dnd_room_combatant_event_keys from public, anon, authenticated;

-- -------------------------------------------------------------------------------------
-- 3) Oda/üye/GM çözümleme YER TUTUCULARI — GERÇEK SÖZLEŞME DOĞRULANANA KADAR HER ZAMAN HATA VERİR
-- -------------------------------------------------------------------------------------
create or replace function dnd_internal.room_id_for_member_v1(p_room_code text, p_invite_key text, p_member_id uuid)
returns uuid
language plpgsql stable security definer
set search_path = pg_catalog, public
as $fn$
begin
  -- [DOĞRULA-2] YER TUTUCU. Gerçek gövde, mevcut A16.15 RPC'lerinin kullandığı doğrulamayla AYNI olmalıdır:
  --   oda kodu + davet anahtarı eşleşmeli VE p_member_id o odanın üyesi olmalı. Eşleşmezse NULL döndür.
  --   (Tablo/sütun adları ve anahtarın hash'li olup olmadığı bu pakette doğrulanamadı; TAHMİN EDİLMEDİ.)
  raise exception 'dnd_combatant:contract_not_verified' using errcode = 'P0001';
end
$fn$;

create or replace function dnd_internal.room_id_for_gm_v1(p_room_code text, p_gm_key text)
returns uuid
language plpgsql stable security definer
set search_path = pg_catalog, public
as $fn$
begin
  -- [DOĞRULA-3] YER TUTUCU. Gerçek gövde: oda kodu + GM anahtarı eşleşirse oda kimliğini, yoksa NULL döndürür.
  raise exception 'dnd_combatant:contract_not_verified' using errcode = 'P0001';
end
$fn$;

-- -------------------------------------------------------------------------------------
-- 4) Saf yardımcılar (JS motorundaki "sunucu çekirdek doğrulaması" S1..S12 ile birebir)
-- -------------------------------------------------------------------------------------
create or replace function dnd_internal.jsonb_int_in_range_v1(p_val jsonb, p_lo bigint, p_hi bigint)
returns boolean
language sql immutable
set search_path = pg_catalog, public
as $fn$
  -- CASE: SQL, AND işlenenlerinin değerlendirme sırasını garanti etmez; dönüşüm yalnızca desen eşleşince yapılır.
  select case
           when p_val is not null and jsonb_typeof(p_val) = 'number' and (p_val #>> '{}') ~ '^-?[0-9]{1,15}$'
             then (p_val #>> '{}')::bigint between p_lo and p_hi
           else false
         end
$fn$;

create or replace function dnd_internal.combatant_core_check_v1(p_rec jsonb)
returns text
language plpgsql immutable
set search_path = pg_catalog, public
as $fn$
-- NULL-GÜVENLİ: her karşılaştırma "is distinct from"/coalesce ile; eksik alan asla sessizce geçmez.
declare
  v_key text;
  v_top constant text[] := array['schemaVersion','actorId','name','entityKind','disposition','awareOfParty','statBlock','defenses','conditions','activeEffects','resources','lifecycle','metadata','revision'];
  v_hp jsonb;
  v_sb jsonb;
  v_ability text;
begin
  if p_rec is null or jsonb_typeof(p_rec) is distinct from 'object' then return 'S1: kayit nesne olmali'; end if;
  for v_key in select jsonb_object_keys(p_rec) loop
    if not (v_key = any (v_top)) then return 'S2: tanimsiz ust duzey alan: ' || v_key; end if;
  end loop;
  foreach v_key in array v_top loop
    if not jsonb_exists(p_rec, v_key) then return 'S2: zorunlu alan eksik: ' || v_key; end if;
  end loop;
  if (p_rec->'schemaVersion') is distinct from '1'::jsonb then return 'S3: schemaVersion 1 olmali'; end if;
  if jsonb_typeof(p_rec->'actorId') is distinct from 'string' then return 'S4: actorId bicimi gecersiz'; end if;
  if (p_rec->>'actorId') !~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$' then return 'S4: actorId bicimi gecersiz'; end if;
  if jsonb_typeof(p_rec->'name') is distinct from 'string' then return 'S5: name 1..100'; end if;
  if char_length(p_rec->>'name') not between 1 and 100 then return 'S5: name 1..100'; end if;
  if jsonb_typeof(p_rec->'entityKind') is distinct from 'string' or not coalesce((p_rec->>'entityKind') = any (array['npc','monster','summon']), false)
     or jsonb_typeof(p_rec->'disposition') is distinct from 'string' or not coalesce((p_rec->>'disposition') = any (array['friendly','neutral','hostile']), false)
     or jsonb_typeof(p_rec->'awareOfParty') is distinct from 'boolean' then return 'S6: entityKind/disposition/awareOfParty gecersiz'; end if;
  v_sb := p_rec->'statBlock';
  if jsonb_typeof(v_sb) is distinct from 'object' then return 'S7: statBlock gecersiz'; end if;
  if jsonb_typeof(v_sb->'hitPoints') is distinct from 'object' or jsonb_typeof(v_sb->'abilityScores') is distinct from 'object' then return 'S7: statBlock gecersiz'; end if;
  if not dnd_internal.jsonb_int_in_range_v1(v_sb->'armorClass', 0, 40) then return 'S7: statBlock gecersiz'; end if;
  v_hp := v_sb->'hitPoints';
  if not dnd_internal.jsonb_int_in_range_v1(v_hp->'current', 0, 99999) or not dnd_internal.jsonb_int_in_range_v1(v_hp->'maximum', 1, 99999)
     or not dnd_internal.jsonb_int_in_range_v1(v_hp->'temporary', 0, 99999) then return 'S7: hitPoints gecersiz'; end if;
  if (v_hp->>'current')::int > (v_hp->>'maximum')::int then return 'S7: hitPoints gecersiz'; end if;   -- sayılar yukarıda doğrulandı
  foreach v_ability in array array['str','dex','con','int','wis','cha'] loop
    if not dnd_internal.jsonb_int_in_range_v1(v_sb->'abilityScores'->v_ability, 1, 30) then return 'S7: abilityScores.' || v_ability || ' gecersiz'; end if;
  end loop;
  if jsonb_typeof(p_rec->'defenses') is distinct from 'object' then return 'S8: defenses nesne olmali'; end if;
  foreach v_key in array array['damageResistances','damageImmunities','damageVulnerabilities','conditionImmunities'] loop
    if jsonb_typeof(p_rec->'defenses'->v_key) is distinct from 'array' then return 'S8: defenses.' || v_key || ' dizi olmali'; end if;
  end loop;
  if jsonb_typeof(p_rec->'conditions') is distinct from 'array' or jsonb_typeof(p_rec->'activeEffects') is distinct from 'array'
     or jsonb_typeof(p_rec->'resources') is distinct from 'array' then return 'S9: dizi sinirlari asildi'; end if;
  if jsonb_array_length(p_rec->'conditions') > 40 or jsonb_array_length(p_rec->'activeEffects') > 60 or jsonb_array_length(p_rec->'resources') > 40 then return 'S9: dizi sinirlari asildi'; end if;
  if jsonb_typeof(p_rec->'lifecycle') is distinct from 'object' then return 'S10: lifecycle gecersiz'; end if;
  if not coalesce((p_rec->'lifecycle'->>'state') = any (array['active','unconscious','dead','defeated','removed']), false)
     or not coalesce((p_rec->'lifecycle'->>'zeroHpPolicy') = any (array['dead','unconscious','defeated','death_saves','manual']), false) then return 'S10: lifecycle gecersiz'; end if;
  if jsonb_typeof(p_rec->'metadata') is distinct from 'object' then return 'S11: metadata nesne olmali'; end if;
  if octet_length(p_rec::text) > 262144 then return 'S12: kayit 256 KB sinirini asiyor'; end if;
  return null;
end
$fn$;

create or replace function dnd_internal.combatant_static_view_v1(p_rec jsonb)
returns jsonb
language sql immutable
set search_path = pg_catalog, public
as $fn$
  select jsonb_build_object(
    'schemaVersion', p_rec->'schemaVersion', 'actorId', p_rec->'actorId', 'name', p_rec->'name', 'entityKind', p_rec->'entityKind',
    'disposition', p_rec->'disposition', 'awareOfParty', p_rec->'awareOfParty', 'defenses', p_rec->'defenses', 'metadata', p_rec->'metadata',
    'statBlock', ((p_rec->'statBlock') #- '{hitPoints,current}') #- '{hitPoints,temporary}',
    'zeroHpPolicy', p_rec #> '{lifecycle,zeroHpPolicy}')
$fn$;

create or replace function dnd_internal.combatant_delta_problem_v1(p_type text, p_old jsonb, p_new jsonb)
returns text
language plpgsql immutable
set search_path = pg_catalog, public
as $fn$
declare
  oc int := (p_old #>> '{statBlock,hitPoints,current}')::int;  ot int := (p_old #>> '{statBlock,hitPoints,temporary}')::int;
  nc int := (p_new #>> '{statBlock,hitPoints,current}')::int;  nt int := (p_new #>> '{statBlock,hitPoints,temporary}')::int;
begin
  if p_type in ('damage', 'damage_and_condition') then
    if nc <= oc and nt <= ot then return null; end if; return 'hasar olayi Can/Gecici Can artiramaz';
  elsif p_type = 'healing' then
    if nc >= oc and nt = ot then return null; end if; return 'iyilestirme olayi Can azaltamaz/Gecici Can degistiremez';
  elsif p_type = 'temporary_hp' then
    if nc = oc and nt >= ot then return null; end if; return 'gecici Can olayi yalnizca Gecici Can artirabilir';
  else
    if nc = oc and nt = ot then return null; end if; return p_type || ' olayi Can/Gecici Can degistiremez';
  end if;
end
$fn$;

-- Tekrar koruma anahtarları: JS motorundaki dedupeKeysForEvent ile AYNI türetme (trim + küçük harf).
create or replace function dnd_internal.combatant_event_dedupe_keys_v1(p_event jsonb)
returns text[]
language plpgsql immutable
set search_path = pg_catalog, public
as $fn$
declare
  v_run  text := p_event->>'actionRunId';
  v_base text;
  v_tgt  text := p_event->>'targetActorId';
  v_pl   jsonb := coalesce(p_event->'payload', '{}'::jsonb);
  v_dmg  text;
  v_cond text;
  v_type text := p_event->>'eventType';
begin
  if v_run is null or v_run = '' then return array[]::text[]; end if;
  v_base := v_run || '|';
  v_dmg  := v_base || 'damage|' || v_tgt || '|' || lower(btrim(coalesce(v_pl->>'damageType', '')));
  v_cond := v_base || 'condition_add|' || v_tgt || '|' || lower(btrim(coalesce(v_pl->>'conditionId', '')));
  if v_type = 'damage' then return array[v_dmg];
  elsif v_type = 'condition_add' then return array[v_cond];
  elsif v_type = 'damage_and_condition' then return array[v_dmg, v_cond];
  elsif v_type = 'condition_remove' then return array[v_base || 'condition_remove|' || v_tgt || '|' || lower(btrim(coalesce(v_pl->>'conditionId', '')))];
  elsif v_type in ('healing', 'temporary_hp') then return array[v_base || v_type || '|' || v_tgt || '|'];
  elsif v_type = 'effect_applied' then return array[v_base || 'effect_applied|' || v_tgt || '|' || lower(btrim(coalesce(v_pl->>'name', '')))];
  end if;
  return array[]::text[];
end
$fn$;

-- -------------------------------------------------------------------------------------
-- 5) RPC'ler (SECURITY DEFINER; kimlik doğrulaması fonksiyon gövdesinde, A16.15 deseniyle)
-- -------------------------------------------------------------------------------------
create or replace function public.dnd_get_room_combatants_v1(p_room_code text, p_invite_key text, p_member_id uuid)
returns jsonb
language plpgsql stable security definer
set search_path = pg_catalog, public
as $fn$
declare
  v_room uuid;
begin
  v_room := dnd_internal.room_id_for_member_v1(p_room_code, p_invite_key, p_member_id);
  if v_room is null then raise exception 'dnd_combatant:unauthorized' using errcode = '42501'; end if;
  return jsonb_build_object(
    'room_code', p_room_code, 'contract', 'combatant.v1',
    'combatants', coalesce((select jsonb_agg(c.record || jsonb_build_object('revision', c.revision) order by c.actor_id)
                             from public.dnd_room_combatants c where c.room_id = v_room), '[]'::jsonb));
end
$fn$;

create or replace function public.dnd_upsert_room_combatant_v1(p_room_code text, p_gm_key text, p_combatant jsonb, p_expected_revision integer default null)
returns jsonb
language plpgsql security definer
set search_path = pg_catalog, public
as $fn$
declare
  v_room  uuid;
  v_bad   text;
  v_actor text;
  v_body  jsonb;
  v_cur   public.dnd_room_combatants%rowtype;
begin
  v_room := dnd_internal.room_id_for_gm_v1(p_room_code, p_gm_key);
  if v_room is null then raise exception 'dnd_combatant:unauthorized' using errcode = '42501'; end if;
  v_bad := dnd_internal.combatant_core_check_v1(p_combatant);
  if v_bad is not null then return jsonb_build_object('status', 'rejected', 'code', 'invalid_combatant', 'message', v_bad); end if;
  v_actor := p_combatant->>'actorId';
  v_body  := p_combatant - 'revision';

  select * into v_cur from public.dnd_room_combatants where room_id = v_room and actor_id = v_actor for update;
  if p_expected_revision is null then
    if found then return jsonb_build_object('status', 'rejected', 'code', 'actor_exists', 'message', 'Bu odada ayni actorId zaten var.'); end if;
    begin
      insert into public.dnd_room_combatants (room_id, actor_id, record, revision) values (v_room, v_actor, v_body, 0);
    exception when unique_violation then
      return jsonb_build_object('status', 'rejected', 'code', 'actor_exists', 'message', 'Bu odada ayni actorId zaten var.');
    end;
    return jsonb_build_object('status', 'saved', 'revision', 0, 'combatant', v_body || jsonb_build_object('revision', 0));
  end if;
  if not found then return jsonb_build_object('status', 'rejected', 'code', 'not_found', 'message', 'Guncellenecek savasci yok.'); end if;
  if v_cur.revision is distinct from p_expected_revision then
    return jsonb_build_object('status', 'stale_revision', 'code', 'stale_revision', 'combatant', v_cur.record || jsonb_build_object('revision', v_cur.revision));
  end if;
  update public.dnd_room_combatants set record = v_body, revision = v_cur.revision + 1, updated_at = now() where room_id = v_room and actor_id = v_actor;
  return jsonb_build_object('status', 'saved', 'revision', v_cur.revision + 1, 'combatant', v_body || jsonb_build_object('revision', v_cur.revision + 1));
end
$fn$;

create or replace function public.dnd_remove_room_combatant_v1(p_room_code text, p_gm_key text, p_actor_id text, p_expected_revision integer, p_removed_at_game_time_seconds integer default null)
returns jsonb
language plpgsql security definer
set search_path = pg_catalog, public
as $fn$
declare
  v_room uuid;
  v_cur  public.dnd_room_combatants%rowtype;
  v_body jsonb;
begin
  v_room := dnd_internal.room_id_for_gm_v1(p_room_code, p_gm_key);
  if v_room is null then raise exception 'dnd_combatant:unauthorized' using errcode = '42501'; end if;
  select * into v_cur from public.dnd_room_combatants where room_id = v_room and actor_id = p_actor_id for update;
  if not found then return jsonb_build_object('status', 'rejected', 'code', 'not_found', 'message', 'Savasci yok.'); end if;
  if (v_cur.record #>> '{lifecycle,state}') = 'removed' then
    return jsonb_build_object('status', 'removed', 'revision', v_cur.revision, 'combatant', v_cur.record || jsonb_build_object('revision', v_cur.revision));
  end if;
  if v_cur.revision is distinct from p_expected_revision then
    return jsonb_build_object('status', 'stale_revision', 'code', 'stale_revision', 'combatant', v_cur.record || jsonb_build_object('revision', v_cur.revision));
  end if;
  v_body := jsonb_set(jsonb_set(v_cur.record, '{lifecycle,state}', '"removed"'::jsonb), '{lifecycle,removedAtGameTimeSeconds}', coalesce(to_jsonb(p_removed_at_game_time_seconds), 'null'::jsonb));
  update public.dnd_room_combatants set record = v_body, revision = v_cur.revision + 1, updated_at = now() where room_id = v_room and actor_id = p_actor_id;
  return jsonb_build_object('status', 'removed', 'revision', v_cur.revision + 1, 'combatant', v_body || jsonb_build_object('revision', v_cur.revision + 1));
end
$fn$;

create or replace function public.dnd_apply_room_combatant_event_v1(
  p_room_code text, p_event jsonb, p_next_combatant jsonb, p_expected_revision integer,
  p_invite_key text default null, p_member_id uuid default null, p_gm_key text default null, p_result jsonb default '{}'::jsonb)
returns jsonb
language plpgsql security definer
set search_path = pg_catalog, public
as $fn$
declare
  v_room    uuid;
  v_role    text;
  v_type    text := p_event->>'eventType';
  v_event   text := p_event->>'eventId';
  v_target  text := p_event->>'targetActorId';
  v_cur     public.dnd_room_combatants%rowtype;
  v_led     public.dnd_room_combatant_events%rowtype;
  v_bad     text;
  v_next    jsonb;
  v_keys    text[];
  v_key     text;
  v_first   text;
  v_new_rev integer;
  v_member_types constant text[] := array['damage','damage_and_condition','healing','temporary_hp','condition_add','condition_remove','effect_applied'];
  v_gm_types     constant text[] := array['saving_throw_resolved','turn_started','turn_ended','round_started','time_advanced','effect_expired','combat_ended'];
begin
  -- 1) yetkilendirme (GM anahtarı varsa GM; yoksa davet anahtarı + üye kimliği)
  if p_gm_key is not null then
    v_room := dnd_internal.room_id_for_gm_v1(p_room_code, p_gm_key); v_role := 'gm';
  else
    v_room := dnd_internal.room_id_for_member_v1(p_room_code, p_invite_key, p_member_id); v_role := 'member';
  end if;
  if v_room is null then raise exception 'dnd_combatant:unauthorized' using errcode = '42501'; end if;

  -- 2) olay çekirdek doğrulaması (E1..E5)
  if p_event is null or jsonb_typeof(p_event) is distinct from 'object' or v_event is null or char_length(v_event) not between 8 and 140 then
    raise exception 'dnd_combatant:invalid_event E1 eventId zorunlu (8..140)' using errcode = '22023'; end if;
  if not coalesce(v_type = any (v_member_types || v_gm_types), false) then raise exception 'dnd_combatant:invalid_event E2 eventType' using errcode = '22023'; end if;
  if coalesce(p_event->>'roomCode', '') is distinct from p_room_code then
    return jsonb_build_object('status', 'rejected', 'code', 'room_mismatch', 'message', 'Olayin roomCode alani cagri odasiyla ayni olmali.'); end if;
  if v_target is null or v_target !~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$' then raise exception 'dnd_combatant:invalid_event E4 targetActorId' using errcode = '22023'; end if;
  if jsonb_typeof(p_event->'payload') is distinct from 'object' or jsonb_typeof(p_event->'source') is distinct from 'object'
     or not dnd_internal.jsonb_int_in_range_v1(p_event->'occurredAtGameTimeSeconds', 0, 2147483647) or not dnd_internal.jsonb_int_in_range_v1(p_event->'round', 0, 9999) then
    raise exception 'dnd_combatant:invalid_event E5 payload/source/zaman' using errcode = '22023'; end if;
  if p_expected_revision is null then raise exception 'dnd_combatant:invalid_event E6 p_expected_revision zorunlu' using errcode = '22023'; end if;
  if v_role = 'member' and not (v_type = any (v_member_types)) then
    return jsonb_build_object('status', 'rejected', 'code', 'event_not_allowed', 'message', 'Bu olay turu yalnizca GM anahtariyla gonderilebilir.'); end if;
  if v_role = 'member' and lower(coalesce(p_event #>> '{source,actorId}', '')) is distinct from p_member_id::text then
    return jsonb_build_object('status', 'rejected', 'code', 'source_mismatch', 'message', 'Uye olaylarinda source.actorId cagiran uyenin kimligi olmali.'); end if;

  -- 3) hedef satırı kilitle (aynı savaşçıya yazanlar sıraya girer) ve idempotency'yi kontrol et
  select * into v_cur from public.dnd_room_combatants where room_id = v_room and actor_id = v_target for update;
  select * into v_led from public.dnd_room_combatant_events where room_id = v_room and event_id = v_event;
  if found then
    return jsonb_build_object('status', 'already_applied', 'code', 'already_applied', 'result', v_led.result,
      'combatant', case when v_cur.actor_id is null then null else v_cur.record || jsonb_build_object('revision', v_cur.revision) end, 'revision', v_cur.revision);
  end if;
  v_keys := dnd_internal.combatant_event_dedupe_keys_v1(p_event);
  foreach v_key in array v_keys loop
    select k.event_id into v_first from public.dnd_room_combatant_event_keys k where k.room_id = v_room and k.dedupe_key = v_key;
    if found then
      select * into v_led from public.dnd_room_combatant_events where room_id = v_room and event_id = v_first;
      return jsonb_build_object('status', 'already_applied', 'code', 'already_applied_action', 'result', coalesce(v_led.result, '{}'::jsonb),
        'combatant', case when v_cur.actor_id is null then null else v_cur.record || jsonb_build_object('revision', v_cur.revision) end, 'revision', v_cur.revision);
    end if;
  end loop;

  -- PROBE (p_next_combatant NULL): yalnızca "bu olay daha önce uygulandı mı?" sorusu; HİÇBİR ŞEY yazılmaz.
  -- İstemci yerel hesabı reddedilen bir eylemi yeniden gönderirken tekrar olup olmadığını anlamak için kullanır.
  if p_next_combatant is null then
    return jsonb_build_object('status', 'not_applied', 'code', 'probe_only', 'revision', v_cur.revision,
      'combatant', case when v_cur.actor_id is null then null else v_cur.record || jsonb_build_object('revision', v_cur.revision) end);
  end if;
  if v_cur.actor_id is null then return jsonb_build_object('status', 'rejected', 'code', 'not_found', 'message', 'Hedef savasci bu odada yok.'); end if;
  if v_cur.revision is distinct from p_expected_revision then
    return jsonb_build_object('status', 'stale_revision', 'code', 'stale_revision', 'combatant', v_cur.record || jsonb_build_object('revision', v_cur.revision)); end if;

  -- 4) sonraki kaydın doğrulaması: çekirdek + statik alanlar + Can yönü tutarlılığı
  v_bad := dnd_internal.combatant_core_check_v1(p_next_combatant);
  if v_bad is not null then return jsonb_build_object('status', 'rejected', 'code', 'invalid_combatant', 'message', v_bad); end if;
  if (p_next_combatant->>'actorId') is distinct from v_target then
    return jsonb_build_object('status', 'rejected', 'code', 'target_mismatch', 'message', 'p_next_combatant.actorId olay hedefiyle ayni olmali.'); end if;
  if (v_cur.record #>> '{lifecycle,state}') = 'removed' then
    return jsonb_build_object('status', 'rejected', 'code', 'target_removed', 'message', 'Cikarilmis savasciya olay uygulanamaz.'); end if;
  v_next := p_next_combatant - 'revision';
  if dnd_internal.combatant_static_view_v1(v_cur.record) is distinct from dnd_internal.combatant_static_view_v1(v_next) then
    return jsonb_build_object('status', 'rejected', 'code', 'static_fields_changed', 'message', 'Stat blogu/savunma/disposition/farkindalik olay yoluyla degistirilemez; GM upsert kullanilmali.'); end if;
  v_bad := dnd_internal.combatant_delta_problem_v1(v_type, v_cur.record, v_next);
  if v_bad is not null then return jsonb_build_object('status', 'rejected', 'code', 'delta_inconsistent', 'message', v_bad); end if;
  if p_result is null or jsonb_typeof(p_result) is distinct from 'object' or octet_length(p_result::text) > 65536 then
    return jsonb_build_object('status', 'rejected', 'code', 'invalid_result', 'message', 'p_result nesne ve <= 64 KB olmali.'); end if;

  -- 5) TEK TRANSACTION (bu fonksiyon çağrısı): kayıt + ledger + tekrar anahtarları birlikte yazılır; herhangi bir hata hepsini geri alır
  v_new_rev := case when v_next is distinct from v_cur.record then v_cur.revision + 1 else v_cur.revision end;
  update public.dnd_room_combatants set record = v_next, revision = v_new_rev, updated_at = now() where room_id = v_room and actor_id = v_target;
  insert into public.dnd_room_combatant_events (room_id, event_id, actor_id, event_type, applied_by, applied_at_game_time_seconds, result)
    values (v_room, v_event, v_target, v_type, v_role, (p_event->>'occurredAtGameTimeSeconds')::int, p_result);
  foreach v_key in array v_keys loop
    insert into public.dnd_room_combatant_event_keys (room_id, dedupe_key, event_id) values (v_room, v_key, v_event);
  end loop;
  return jsonb_build_object('status', 'applied', 'revision', v_new_rev, 'result', p_result, 'combatant', v_next || jsonb_build_object('revision', v_new_rev));
end
$fn$;

-- -------------------------------------------------------------------------------------
-- 6) Yetkiler: PUBLIC'ten al; yalnızca istemci rollerine ver ([DOĞRULA-4])
-- -------------------------------------------------------------------------------------
revoke all on function public.dnd_get_room_combatants_v1(text, text, uuid)                                   from public;
revoke all on function public.dnd_upsert_room_combatant_v1(text, text, jsonb, integer)                        from public;
revoke all on function public.dnd_remove_room_combatant_v1(text, text, text, integer, integer)                from public;
revoke all on function public.dnd_apply_room_combatant_event_v1(text, jsonb, jsonb, integer, text, uuid, text, jsonb) from public;
revoke all on function dnd_internal.room_id_for_member_v1(text, text, uuid)  from public, anon, authenticated;
revoke all on function dnd_internal.room_id_for_gm_v1(text, text)           from public, anon, authenticated;
revoke all on function dnd_internal.jsonb_int_in_range_v1(jsonb, bigint, bigint) from public, anon, authenticated;
revoke all on function dnd_internal.combatant_core_check_v1(jsonb)           from public, anon, authenticated;
revoke all on function dnd_internal.combatant_static_view_v1(jsonb)          from public, anon, authenticated;
revoke all on function dnd_internal.combatant_delta_problem_v1(text, jsonb, jsonb) from public, anon, authenticated;
revoke all on function dnd_internal.combatant_event_dedupe_keys_v1(jsonb)    from public, anon, authenticated;

grant execute on function public.dnd_get_room_combatants_v1(text, text, uuid)                                   to anon, authenticated;
grant execute on function public.dnd_upsert_room_combatant_v1(text, text, jsonb, integer)                        to anon, authenticated;
grant execute on function public.dnd_remove_room_combatant_v1(text, text, text, integer, integer)                to anon, authenticated;
grant execute on function public.dnd_apply_room_combatant_event_v1(text, jsonb, jsonb, integer, text, uuid, text, jsonb) to anon, authenticated;

commit;
