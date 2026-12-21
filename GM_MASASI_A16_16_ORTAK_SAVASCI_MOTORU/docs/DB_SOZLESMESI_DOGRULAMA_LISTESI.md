# DB Sözleşmesi Doğrulama Listesi — `room_combatants_v1` (BLOKAJ)

**Durum: SQL dağıtıma KAPALIDIR.** Teslim paketinde gerçek Supabase SQL dosyaları (migration'lar, `dnd_rooms`/oyuncu şeması, üyelik/anahtar doğrulama fonksiyonları, mevcut RLS ve SECURITY DEFINER desenleri) **yoktu**. A16.15 HTML yalnızca RPC *çağrı biçimlerini* gösterir; veritabanı şemasını ve izinlerini kanıtlamaz. Bu yüzden:

* `supabase/migrations/` **oluşturulmadı** (`supabase db push` taslağı yanlışlıkla dağıtamasın diye).
* Taslak `supabase/proposed/PROPOSED_NOT_DEPLOYABLE_…_room_combatants_v1.sql` ilk komutta **bilerek hata veren GUARD** taşır ve oda/üye/GM çözümleme fonksiyonları **her çağrıda hata veren (fail-closed) yer tutuculardır.**
* Canlı Supabase'e hiçbir bağlantı kurulmadı, hiçbir şey yazılmadı.

## Doğrulanan (A16.15 kaynak kodundan, dolaylı kanıt)

| Bilgi | Kanıt (A16.15 istemcisi) | Not |
|-------|--------------------------|-----|
| Üye RPC deseni | `dnd_roll_dice`, `dnd_save_character_v3`, `dnd_update_quick_stats`, `dnd_submit_chat`, `dnd_submit_action`, `dnd_roll_ability_check` → `p_room_code` + `p_invite_key` + `p_member_id`. (`dnd_get_snapshot` yalnızca `p_room_code` + `p_invite_key` alır.) | Parametre adları adapter/SQL'de aynen kullanıldı; `dnd_get_room_combatants_v1` üyelik doğrulamasını sıkı tutmak için `p_member_id`'yi de ister |
| GM RPC deseni | `dnd_grant_test_xp` (`p_room_code`, `p_gm_key`, `p_member_id`, …) ve `dnd_apply_gm_update_v1/v2/v3` (`p_room_code`, `p_gm_key`, `p_reply`, `p_update`, …) | Yeni GM RPC'leri `p_room_code` + `p_gm_key` kullanır |
| Oturum alanları | `session.{code, inviteKey, memberId, gmKey, roomId}`; `dnd_create_room` çıktısında `room_id` | `room_id` **tipi bilinmiyor** |
| Snapshot | `room.{room_code, room_name, turn_no, gm_memory, world_state}`, `players[].{id, role, display_name, character}` | PK/sütun adları bilinmiyor |

## Doğrulanamayan (BLOKAJ maddeleri) — her biri taslakta `[DOĞRULA-n]` ile işaretli

| # | Doğrulanacak | Nasıl doğrulanır | Taslaktaki etkisi |
|---|--------------|------------------|-------------------|
| 1 | `dnd_rooms` tablo adı, PK adı/tipi (uuid mi?) | `\d public.dnd_rooms`; `supabase/migrations/*` içinde `create table … dnd_rooms` | `room_id uuid` sütunları ve (yorumlu) FK |
| 2 | Davet anahtarı + üye doğrulaması: düz metin mi, hash mi; üye tablosu/sütunları | Mevcut `dnd_get_snapshot` veya `dnd_roll_dice` fonksiyon gövdesi (`select pg_get_functiondef(…)`) | `dnd_internal.room_id_for_member_v1` gövdesi |
| 3 | GM anahtarı doğrulaması; SECURITY DEFINER sahibinin RLS'i atlayıp atlamadığı | `dnd_grant_test_xp` gövdesi; fonksiyon sahibi (`pg_proc.proowner`) ve `BYPASSRLS` | `dnd_internal.room_id_for_gm_v1` gövdesi; "FORCE RLS yok" varsayımı |
| 4 | Mevcut RPC'lerin EXECUTE yetkileri (anon/authenticated) | `has_function_privilege('anon', oid, 'execute')` (verify betiği Bölüm 1) | `grant execute … to anon, authenticated` |
| 5 | Rol modeli: oda sahibi/üye dışında rol var mı (ör. `role='gm'`) | `dnd_players` şeması ve politika dökümü | Yetki matrisi (GM-only / üye olay türleri) |

## Dağıtım öncesi sıra (öneri)

1. Yukarıdaki 5 maddeyi gerçek SQL'e bakarak kapat; her `[DOĞRULA-n]` işaretini ve ilgili yer tutucu gövdeyi güncelle.
2. Taslağı **scratch** bir Postgres'e uygula (GUARD kaldırılmış kopya, FK'siz) ve `verify_room_combatants_v1.sql`'i çalıştır (RPC mantığını yer tutucu stub'larla sınar; sonunda `rollback`). **Bu betik bu teslimatta ÇALIŞTIRILMADI.**
3. `python3 tools/sql_static_review.py <migration> <rollback>` çıktısı temiz olmalı (araç gerçek ayrıştırıcı değildir).
4. Staging Supabase'te uygula; adapter ile uçtan uca dene; `supabase/migrations/<timestamp>_room_combatants_v1.sql` olarak taşı.
5. Canlıya yalnızca bundan sonra.
