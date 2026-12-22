# A16.35.0 RPC envanteri

Kaynak satırları özgün HTML dosyasına aittir. Dinamik RPC adları ayrıca incelenmelidir.

| RPC | Bölüm | Satır | Geçiş |
|---|---|---|---|
| dnd_roll_ability_check | rollInitiativeRequest, resolveConcentrationSave | 2005, 10864, 10867 | S-02 yönlendirmesi |
| dnd_create_room | createRoom | 2320 | S-02 yönlendirmesi |
| dnd_join_room | joinRoom | 2334 | S-02 yönlendirmesi |
| dnd_get_character_library | loadCharacterLibrary | 2360 | Mevcut RPC; sunucu izniyle doğrulanmalı |
| dnd_save_character_library | saveCharacterLibraryEntries | 2371 | Mevcut RPC; sunucu izniyle doğrulanmalı |
| dnd_get_player_snapshot_v1 | loadSnapshot, resolveConcentrationSave | 2696, 10871 | S-02 yönlendirmesi |
| dnd_get_gm_memory_v1 | loadSnapshot | 2704 | Mevcut RPC; sunucu izniyle doğrulanmalı |
| dnd_roll_dice | inventoryResolveTriggeredMechanics, processInventoryEffectClockSnapshot, inventoryRollSavingThrowForActor, inventoryRollExpression, resolveInventoryStructuredAction, useInventoryItemAction, performInventoryWeaponAttack, runSharedRoll, rollAbilityCheck, performSpellRest, submitAction | 4483, 5365, 5374, 5378, 5381, 5461, 5464, 5472, 5504, 5589, 5594, 5595, 5595, 5603, 5604, 5605, 5664, 5665, 5667, 5668, 5669, 5671, 5673, 5674, 5674, 10661, 10689, 10690, 10691, 10807, 11066 | Serbest ekranı S-02; diğer mekanik çağrılar engelli ve geçiş bekliyor |
| dnd_get_journal_archive | loadJournalArchive | 6759 | S-02 yönlendirmesi |
| dnd_submit_chat | submitPartyRestEvent, submitChatMessage | 8230, 10891 | S-02 yönlendirmesi |
| dnd_get_narrative_context_v1 | fetchNarrativeContextV1 | 9443 | Mevcut RPC; sunucu izniyle doğrulanmalı |
| dnd_search_gm_memory_archive_v1 | searchGMArchiveV4 | 10401 | Mevcut RPC; sunucu izniyle doğrulanmalı |
| dnd_search_gm_story_archive_v1 | searchGMStoryArchiveV1 | 10430 | Mevcut RPC; sunucu izniyle doğrulanmalı |
| dnd_get_gm_inventory_delta_v4 | copyPacket | 10505 | Mevcut RPC; sunucu izniyle doğrulanmalı |
| dnd_update_quick_stats | saveQuickStatsValues | 10608 | S-02 yönlendirmesi |
| dnd_grant_test_xp | grantTestXP | 10628 | Eski test/tanı RPC kapalı |
| dnd_save_character_v4 | persistCharacterRecord | 10821 | S-02 yönlendirmesi |
| dnd_submit_action | submitAction | 11054 | S-02 yönlendirmesi |
| dnd_debug_character_ability_parity | saveCharacter | 11287 | Eski test/tanı RPC kapalı |
| dnd_record_memory_shadow_v1 | persistMemoryShadowRunV1 | 11481 | Mevcut RPC; sunucu izniyle doğrulanmalı |
| dnd_get_memory_shadow_history_v1 | loadMemoryShadowHistoryV1 | 11497 | Mevcut RPC; sunucu izniyle doğrulanmalı |
| dnd_get_gm_update_v4_narrative_retry_status_v1 | tryPreviewNarrativeRetry | 11873 | Mevcut RPC; sunucu izniyle doğrulanmalı |
| dnd_apply_gm_update_v4_narrative_retry_v1 | applyGMReply | 11929 | Mevcut RPC; sunucu izniyle doğrulanmalı |
| name (dinamik) | rpc | 2145 | Çalışma zamanında RPC izin listesiyle doğrulanmalı |
| rpcName (dinamik) | applyGMReply | 11950 | Çalışma zamanında RPC izin listesiyle doğrulanmalı |

## İstemci tarafı kapalı varsayılan (S-02 geçişi)

Ana HTML'deki `s02Route` yalnızca aşağıdaki eski `dnd_*` uçlarına doğrudan devam izni verir; PR #9 migration'ındaki GM-key kontrolü ve ayrı Library erişim anahtarları aynen geçerlidir:

- GM/V4 ve anlatı: `dnd_apply_gm_update_v4`, `dnd_get_gm_memory_v1`, `dnd_publish_gm_reply_v2`, `dnd_get_gm_inventory_delta_v4`, `dnd_ack_gm_inventory_batch_v4`, `dnd_get_gm_update_v4_narrative_retry_status_v1`, `dnd_apply_gm_update_v4_narrative_retry_v1`, `dnd_get_narrative_context_v1`, `dnd_set_narrative_npc_private_agenda_v1`, `dnd_get_memory_shadow_history_v1`, `dnd_search_gm_memory_archive_v1`, `dnd_search_gm_story_archive_v1`, `dnd_record_memory_shadow_v1`.
- Karakter Kütüphanesi: `dnd_get_character_library`, `dnd_save_character_library`.

Bunlar PR #9/PR #9'a bağlı makbuz migration'ında açıkça grant edilmiş çağrılardır; istemcide izin listesinde bulunmaları bu fonksiyonların bağımsız GM anahtarı / Library anahtarı denetimini atlamaz.

Oda oluşturma/katılma, snapshot, karakter kaydı, sohbet, günlük arşivi, hızlı istatistik, yetenek kontrolü ve makbuzla hamle gönderimi S-02 RPC'lerine yönlendirilir. `dnd_roll_dice` mekanik kullanımda açık hata döndürür; eski V1–V3 GM update, V3 karakter kaydı, test XP, parity/debug ve diğer tanımsız eski `dnd_*` çağrıları istemci yönlendiricisinde kapalıdır. Serbest zar ayrı `s02_free_roll` akışıdır.
