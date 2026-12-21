# Güvenlik, Veri Bütünlüğü, Veri Migrasyonu ve Rollback Notları

> Bu notlar **önerilen** (dağıtılmamış, çalıştırılmamış) SQL için geçerlidir. Gerçek Postgres doğrulaması yapılmadı; aşağıdaki iddialar "tasarım + bellek içi model testi + SQL statik inceleme" düzeyindedir ve her satırda bu ayrım korunur.

## 1. Yetki modeli (öneri; [DOĞRULA-5])

| İşlem | Kimlik bilgisi | Kural |
|-------|----------------|-------|
| `dnd_get_room_combatants_v1` | `p_room_code` + `p_invite_key` + `p_member_id` | Üye, yalnızca **kendi odasının** kayıtlarını okur. Oda yokluğu ile yetkisizlik **ayırt edilemez** (`dnd_combatant:unauthorized`, SQLSTATE 42501). |
| `dnd_upsert_room_combatant_v1`, `dnd_remove_room_combatant_v1` | `p_room_code` + `p_gm_key` | Savaşçı oluşturma, stat bloğu, savunma, `disposition`, `awareOfParty` değişikliği **yalnızca GM anahtarıyla**. |
| `dnd_apply_room_combatant_event_v1` | GM anahtarı **veya** davet anahtarı + üye kimliği | Üye: yalnızca `damage`, `damage_and_condition`, `healing`, `temporary_hp`, `condition_add`, `condition_remove`, `effect_applied`; `source.actorId` çağıran üyenin kimliği olmalı. GM: tüm 14 tür (saat/tur olayları ve `saving_throw_resolved` yalnızca GM). |

Tablolar: RLS açık, **politika yok**, `anon/authenticated/PUBLIC`'ten `REVOKE ALL`. Doğrudan tablo erişimi yoktur; yalnızca `SECURITY DEFINER` + `search_path = pg_catalog, public` sabit RPC'ler. Dahili yardımcılar `dnd_internal` şemasında, hiçbir istemci rolüne açık değildir.

## 2. Doğrulanmış / doğrulanmamış güvenlik iddiaları

| İddia | Kanıt düzeyi |
|-------|--------------|
| Yetkilendirme tablo erişiminden önce yapılır, RPC'ler PUBLIC'ten REVOKE edilir, tablolarda RLS açık/politika yok, SECURITY DEFINER'larda `search_path` sabit, dinamik SQL yok, yıkıcı komut yok | **SQL statik inceleme** (21 denetim) + **17 mutasyon testi** (bilerek bozulan SQL'de araç hata verir). Gerçek Postgres'te **doğrulanmadı**. |
| Oda izolasyonu, idempotency, revizyon, atomiklik, yetki matrisi davranışları | **Bellek içi referans modeli** (JS) ile test edildi; model SQL'in **bağımsız yeniden yazımıdır**, SQL'i çalıştırmaz. `verify_room_combatants_v1.sql` bu davranışları SQL'de sınamak için hazırdır ama **çalıştırılmadı**. |
| Gerçek oda/üye/GM çözümlemesi | **Doğrulanamadı** (yer tutucular fail-closed; BLOKAJ). |
| `SECURITY DEFINER` fonksiyon sahibinin RLS'i atlayabildiği | **Varsayım** [DOĞRULA-3]. |

## 3. Kalan güvenlik riskleri (bilerek açıkça yazıldı)

1. **Üye, kendi gönderdiği sonuç kaydına güvenilir.** Hasar hesabı istemcide (motor) yapılır; sunucu `p_next_combatant`'ı *doğrular* (çekirdek şema, statik alanların değişmemesi, Can yönü tutarlılığı, olay türü izin listesi, kaynak kimliği) ama hasarı **yeniden hesaplamaz**. Kötü niyetli bir üye, yönü tutarlı kaldığı sürece bir hasar olayında Can'ı istediği kadar azaltabilir/Geçici Can'ı sıfırlayabilir. Bu, A16.15'in oyuncuya kendi karakter kaydını (`dnd_save_character_v3`) yazdırma güven modeliyle aynı seviyededir (masa arkadaşları). **Sertleştirme önerisi (A16.17+):** hasar çözümünün SQL'de (aynı altın vektörlerle) yeniden uygulanması veya üye olaylarının GM onayına bağlanması.
2. **Olay ledger'ı sınırsız büyür.** Kayıtlar küçüktür (≤ 64 KB `result`, tipik ≪ 1 KB); bekletme/temizleme politikası yoktur. Öneri: savaş bittikten sonra GM tetiklemeli temizleme.
3. **Tekrar-koruma anahtarı normalizasyonu** JS ve SQL'de `lower(btrim())` ile aynıdır; **ASCII dışı** adlarda (ör. Türkçe İ/ı) JS `toLowerCase` ile Postgres `lower()` arasında fark olabilir. Etki: yalnızca aynı eylemin *farklı yazımla* yeniden gönderilmesinde ek koruma kaçabilir; `eventId` idempotency'si etkilenmez.
4. **Üye kimliği büyük/küçük harf**: sunucu `source.actorId`'yi küçük harfe çevirip `p_member_id::text` ile karşılaştırır (UUID kanonik küçük harftir); farklı biçimli kimlik gönderen istemci `source_mismatch` alır.
5. **Host çevrimdışıyken tur olayları üretilmez** (bkz. entegrasyon rehberi §4). Güvenlik değil, doğruluk riskidir.
6. `dnd_remove_room_combatant_v1` **yumuşak** silmedir (`lifecycle.state='removed'`); aynı `actorId` yeniden kullanılacaksa GM kaydı `upsert` ile yeniden etkinleştirir. Sert silme (purge) sağlanmadı.

## 4. Veri bütünlüğü kuralları (uygulanan)

* `(room_id, actor_id)` birincil anahtar → oda başına tekil savaşçı; başka odada aynı `actorId` çakışmaz.
* `(room_id, event_id)` birincil anahtar → oda başına tekil olay; başka odanın `eventId`'si etkilemez.
* `(room_id, dedupe_key)` birincil anahtar → aynı `actionRunId` + tür + hedef için ikinci uygulama engellenir.
* `actor_id ~ '^npc:[a-z0-9][a-z0-9_-]{1,78}$'`, `record->>'actorId' = actor_id`, kayıt ≤ 256 KB, `revision ≥ 0`.
* Kayıt + ledger + tekrar anahtarları **tek fonksiyon çağrısı = tek transaction** içinde yazılır; herhangi bir hata hepsini geri alır (modelde `failBeforeCommit` ile test edildi).
* Eşzamanlılık: hedef satır `FOR UPDATE` ile kilitlenir; `p_expected_revision` uyuşmazlığı `stale_revision` döner; sessiz üzerine yazma yoktur.
* Revizyon yalnızca kayıt içeriği değiştiğinde artar.

## 5. Veri migrasyonu

* **Mevcut veri taşınmaz.** Yeni tablolar boştur; `gm_memory.npcs` (lore) ve `dnd_players.character` **okunmaz, yazılmaz, kopyalanmaz.**
* Lore NPC → savaşçı dönüşümü **otomatik değildir** (kabul #06): GM, stat bloğunu gerçek kaynaktan girerek `upsertCombatant` ile kayıt açar; bağ gerekirse `metadata.loreNpcKey`.
* Mevcut oyunlar için herhangi bir geriye dönük doldurma yoktur; özellik kullanılmayan odalarda tablolar boş kalır.

## 6. Rollback

* `supabase/proposed/PROPOSED_NOT_DEPLOYABLE_…rollback.sql`: yalnızca bu migration'ın **yeni** nesnelerini `DROP … IF EXISTS` ile kaldırır, `CASCADE` kullanmaz (araç bunu denetler).
* **Veri kaybı uyarısı:** rollback tabloları siler; savaşçı kayıtları ve ledger kalıcı kaybolur → önce yedek.
* İstemci tarafı rollback: adapter/motor A16.15'e *eklenti* olduğundan, A16.16 entegrasyonu geri alınırken yalnızca iki betik ve çağrı noktaları çıkarılır; A16.15 oyuncu akışı etkilenmez. A16.10–A16.15 geri dönüş dosyaları korunur.
