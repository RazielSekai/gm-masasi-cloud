-- =====================================================================================
-- GM MASASI A16.16 — room_combatants_v1 GERİ ALMA (PROPOSED / NOT DEPLOYABLE UNTIL DB CONTRACT VERIFIED)
-- UYARI: Tabloları siler → savaşçı kayıtları ve olay ledger'ı KALICI OLARAK kaybolur. Önce yedek alın.
-- Yalnızca bu migration'ın oluşturduğu YENİ nesneleri kaldırır; mevcut hiçbir nesneye dokunmaz.
-- =====================================================================================
begin;

drop function if exists public.dnd_apply_room_combatant_event_v1(text, jsonb, jsonb, integer, text, uuid, text, jsonb);
drop function if exists public.dnd_remove_room_combatant_v1(text, text, text, integer, integer);
drop function if exists public.dnd_upsert_room_combatant_v1(text, text, jsonb, integer);
drop function if exists public.dnd_get_room_combatants_v1(text, text, uuid);

drop table if exists public.dnd_room_combatant_event_keys;
drop table if exists public.dnd_room_combatant_events;
drop table if exists public.dnd_room_combatants;

drop function if exists dnd_internal.combatant_event_dedupe_keys_v1(jsonb);
drop function if exists dnd_internal.combatant_delta_problem_v1(text, jsonb, jsonb);
drop function if exists dnd_internal.combatant_static_view_v1(jsonb);
drop function if exists dnd_internal.combatant_core_check_v1(jsonb);
drop function if exists dnd_internal.jsonb_int_in_range_v1(jsonb, bigint, bigint);
drop function if exists dnd_internal.room_id_for_gm_v1(text, text);
drop function if exists dnd_internal.room_id_for_member_v1(text, text, uuid);
-- Şema yalnızca BOŞSA silinir (CASCADE kullanılmaz; başka nesne varsa hata verir ve dokunmaz).
drop schema if exists dnd_internal;

commit;
