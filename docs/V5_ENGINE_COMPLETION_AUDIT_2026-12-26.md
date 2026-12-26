# GM Masası V5 — Motor Tamamlama Teknik Denetimi

**Tarih:** 2026-12-26  
**Repo:** `RazielSekai/gm-masasi-cloud`  
**Dal:** `feature/v5-full-integration-20261226`  
**Denetim tabanı:** `7f817b48538f75c5a95d31bf4c8ad09c4f558e19` öncesi kod/dokümantasyon çizgisi.  
**Canlı DB:** `bfngnzjgozrlpaavlhjk`, PostgreSQL 17.12.

Bu kayıt, “motorlar tamam mı?” sorusuna kaynak kod ve canlı katalog üzerinden yanıt vermek ve sonraki geliştirmeyi yanlış bir hazır olma varsayımıyla başlatmamak için oluşturulmuştur. Bu denetimde canlı DB'ye yazılmamış, migration uygulanmamış ve Edge Function deploy edilmemiştir.

## 1. Sonuç

- **Hikâye hattı:** V5 Runtime → mevcut Orchestrator → GM Context / Anlatı Yönetmeni / NPC Personality / V4 anlatı adaptörü zinciri otomatik ve izole kabul testlerinden geçmiştir. Gerçek Gemini sağlayıcı çağrısı ve iki ayrı gerçek oyuncu oturumuyla tarayıcı kabulü henüz kanıtlanmamıştır.
- **Mekanik hattı:** Encounter oluşturma, oda kapsamı, NPC profili ve S-02 inisiyatif alımı/commit'i vardır. Fakat saldırıdan HP/koşul değişikliğine kadar tam oyun aksiyonu V5 Combat Owner tarafından yürütülmez. Spell Engine planlama/çözümleme kütüphanesi düzeyindedir; Spell Owner ve kaynaklarla savaş olaylarını birlikte commit eden işlem yoktur.
- **Dolayısıyla ürün, tam D&D 5e 2014 savaş/büyü oynanışı için tamamlanmış değildir.**

## 2. Kaynakta doğrulanan mekanik boşluklar

### 2.1 V5 Combat Owner'ın bugünkü komut yüzeyi dar

- `supabase/functions/gm-v5-runtime/handler.ts`: `execute`, `query_operation`, `query_active_encounter`, `resolve_initiative`, `narrative.turn`, `narrative.gm_turn` komutlarını kabul eder.
- `supabase/functions/gm-v5-combat-owner/handler.ts`: `execute` (encounter create), `query_result`, `query_encounter`, `resolve_initiative` eylemlerini kabul eder.
- `supabase/migrations/20261226010000_v5_core_01a_encounter_shell.sql`: encounter roster'ındaki oyuncu satırı şu an yalnızca `actor_id`, `display_name`, `actor_type=player` içerir; onaylı karakterin mekanik profili ve S-02 sheet revision'ı combatant otoritesine aktarılmaz.
- `gm_combat.encounters.initiative_state` sıralama verisidir; tek başına 5e aksiyon/bonus/tepki/hareket/koşul state makinesi değildir.
- Canlı RPC kataloğunda encounter oluşturma/okuma, NPC profili, inisiyatif commit ve S-02 zar uçları vardır; genel saldırı, hasar, iyileştirme, aksiyon ekonomisi, koşul ve tur commit uçları yoktur.

### 2.2 Oyuncu karakteri, NPC motoruyla aynı veri modeli değildir

- `GM_MASASI_A16_16_ORTAK_SAVASCI_MOTORU/src/combatant-engine.v1.js` ve Edge kopyası NPC/canavar/summon kimlikleri (`npc:<slug>`) için yazılmıştır. Oyuncu karakterini bu motorun NPC şemasına dönüştürmek doğru değildir.
- Oyuncu karakterinin kanonik kaydı `public.dnd_players.character`; S-02'nin zar hesabında kullandığı GM onaylı kopya `gm_s02.bindings.approved_sheet` ve `revision/approved_revision` alanlarıdır.
- Karakter şemasında `hp`, `maxHp`, `tempHp`, `ac`, `speed`, `abilityScores`, `inventoryState`, `spellcasting`, `conditions` bulunur. Bu alanların bir kısmı mevcut uygulamanın normalizasyon/ekipman hesaplayıcılarında hesaplanır; mekanik otorite bunları istemci metninden kabul etmemelidir.

### 2.3 Mevcut UI savaş ekonomisini ve büyü kaynağını sunucu komutundan önce kaydediyor

`s02/GM_Masasi_A16_35_1_S02.html` içindeki `submitAction`:
- Eylem/bonus/tepki kullanımlarını `turnEconomy` olarak karakter kaydına yazar.
- Büyü yuvası, büyü puanı, Arcanum ve konsantrasyon değişikliklerini `persistCharacterRecord` ile kaydeder.
- Ardından `dnd_submit_action` ile oyuncu metnini yollar.
- Eylem metni kaydedilemezse istemci rollback deniyor; fakat eylem metni kaydedildikten sonra büyünün mekanik sonucu daha sonra reddedilirse kaynak iadesini yöneten atomik Spell Owner yoktur.

Bu nedenle `character.turnEconomy` ve oyuncu kaynak tüketimi henüz V5'in imzalı, sunucu-otoriteli combat operation/receipt/atomic commit zincirine bağlı değildir. İstemci tarafı hesaplama gelecekteki owner'ın yerine kullanılamaz.

### 2.4 S-02 zar makbuzları saldırı ve hasar zarlarını kapsamıyor

`supabase/migrations/20261225090000_s02_multi_player_gm_roll_requests_v1.sql`:
- `request_kind` yalnızca `check` ve `initiative`.
- `s02_roll_gm_request` yalnızca yetenek kontrolü/kurtarma ve inisiyatif işaretlerini ayrıştırır.
- Silah saldırısı, silah hasar zarı, büyü saldırısı, büyü hasarı, eşya saldırısı için yetkili makbuz sözleşmesi henüz yoktur.

Bu uçlar eklenirken oyuncunun istemci tarafından gönderdiği saldırı bonusu/zar sonucu kabul edilmemeli; onaylı karakter/eşya snapshot'ı, hedef profili, S-02 izin/receipt ve idempotency aynı sunucu işleminin parçası olmalıdır.

### 2.5 Bağımsız GM Savaş Motoru 0 üretim sahibi değil

`GM_MASASI_A16_16_ORTAK_SAVASCI_MOTORU/GM_SAVAS_MOTORU_0/combat-turn-engine.js` ve 12/12 testi, in-memory prototip doğrulamasıdır. PostgreSQL revision, V5 Runtime attestation, S-02 makbuzları, PC/NPC ayrı state kaynakları ve atomik kalıcı commit'e bağlı değildir. Üretime doğrudan bağlanmamalıdır. Kuralları ve davranışları V5 Combat Owner gereksinimlerine göre taşınmalı/karşılaştırılmalı, prototipin tamamı körlemesine alınmamalıdır.

## 3. Spell Engine V1'nin tamamlanması için gerekenler

Mevcut modüller:
- `spell-engine.v1.js`: büyü erişimi, kaynak/slot planı, upcast, ritüel ve aksiyon ekonomisi planı hazırlar; kaynak tüketmez.
- `spell-operation.v1.js`: operation kimliği, tekrar güvenliği, receipt ve terminal durum sözleşmesi.
- `spell-resolver.v1.js`: yalnızca `attack` ve `damage` efekt reçetelerini çözer; diğer efekt türleri fail-closed.
- `spell-battle-adapter.v1.js`: A16.16 üzerinde typed event dry-run yapar; atomic commit bağımlılığı yoksa `ATOMIC_COMMIT_UNAVAILABLE` ile durur.

Gerekli kapatma işleri:
1. Runtime'dan ayrı bir Spell Owner komutu/endpoint'i ve dar capability listesi.
2. Oyuncunun güncel, GM onaylı karakter revizyonu ve büyü erişim snapshot'ının sunucuda doğrulanması.
3. S-02 makbuzlarıyla bağlanmış saldırı/kurtarma/hasar zar planları; oyuncu tarafından zar sonucu veya bonus override gönderimini reddetme.
4. Spell slot, pact slot, sorcery point, arcanum, item charge, bonus/action/reaction ve concentration güncellemelerini Combat Owner event'leriyle **tek transaction** içinde commit etme.
5. Attack/damage dışındaki efektler için typed handler registry (iyileştirme, koşul, alan/konum, hareket, çağırma, görünürlük, konsantrasyon vb.); desteklenmeyen efektler açıkça reddedilmeli.
6. Başarısız/tekrar/çakışan operation testleri ve V4 karakter/spell state için veri kayıpsız geçiş.

## 4. Ölüm Kurtarmaları 2014

- Panel iki HTML dosyasına gömülmüş; izole PostgreSQL 17 kabulü #51962828589 içinde geçti.
- Canlı migration listesinde `20261226180000_death_saves_2014` yok; canlıda `gm_death2014` şeması ve RPC'leri yok.
- `death2014/README.tr.md` açıkça eski HP/iyileştirme yollarının tamamının ölüm olaylarına yönlendirilmediğini ve V5 encounter turunun ölüm zarı tetikleyicisi olarak bağlanmadığını söyler.
- Bu yüzden canlı migration henüz güvenle uygulanamaz. Önce V5 Combat Owner tüm HP değişikliklerini yönetmeli ve ölüm olayları aynı operation transaction'ında yürütülmelidir. Sonra geriye uyum/rollback ve canlı kabul yapılmalıdır.

## 5. Hikâye motorunda kalan dış kabul

- Canlı `gm-orchestrator` v3 Edge Function kodu Google Gemini Interactions API'ye `https://generativelanguage.googleapis.com/v1beta/interactions` üzerinden `GEMINI_API_KEY` başlığıyla çağrı yapacak şekilde yapılandırılmıştır; varsayılan model `gemini-3.1-flash-lite`, `store:false`.
- Edge Function ACTIVE; gerçek sağlayıcı anahtarının mevcut olduğu veya gerçek sağlayıcı çağrısının başarıyla tamamlandığı bu incelemede doğrulanmadı. Secret değeri okunmadı.
- Gerçek iki oyuncu tarayıcı oturumu, oturum yenileme, eşzamanlı mesaj/GM turu ve gerçek Gemini çağrısı ile çok oyunculu kabul testi henüz yapılmadı.
- Otomatik hikâye/Runtime CI kanıtları önceki test kapanış kaydında yer alır; bunlar canlı sağlayıcı testi olarak sunulmamalıdır.

## 6. Canlı güvenlik kontrolü

Supabase tablo kontrolü, aşağıdaki 8 iç tablonun RLS ayarının kapalı olduğunu bildirdi:
- `gm_combat.trusted_runtime_keys`
- `gm_runtime.room_scopes`
- `gm_runtime.operations`
- `gm_runtime.outbox_delivery_ledger`
- `gm_combat.encounters`
- `gm_combat.owner_command_receipts`
- `gm_combat.domain_events`
- `gm_combat.transactional_outbox`

Aynı anda canlı yetki sorgusu, `anon` ve `authenticated` için bu şemalarda `USAGE` izni ve bu tablolarda SELECT/INSERT izinlerinin olmadığını doğruladı. Bu nedenle RLS kapalı uyarısı gerçek bir savunma-derinliği eksikliğidir; bu sorgular doğrudan istemci erişiminin açık olduğunu kanıtlamaz. Güvenlik danışmanı uyarısı kapanmalı; ancak RLS enable politikası service-role/SECURITY DEFINER Owner işlevleriyle test edilmeden production'a uygulanmamalıdır.

## 7. Uygulama sırası ve kabul kapıları

### P0 — Combat Owner ve PC/NPC combat state
- PC combat profile projection: yalnız güncel S-02 onaylı sheet revision'ından; PC kimlikleri NPC motoruna dönüştürülmeden.
- Encounter içinde server-authoritative actor/turn/action/bonus/reaction/movement state.
- Weapon/equipment snapshot doğrulama ve D&D 5e 2014 weapon attack/damage resolver.
- S-02 typed attack/save/damage receipts ve idempotent operation.
- PC HP ile NPC state event'lerini ve encounter revision'ını tek atomik commit'te yaz.
- UI yalnız Runtime komutu gönderir; turn economy/HP/damage/attack hesabını istemci kalıcılaştırmaz.

**Kabul:** çok oyunculu 4 PC + NPC encounter; aynı komut tekrarında tek sonuç; eski revision çatışması; oyuncu başka oyuncunun aktörünü/roll receipt'ini kullanamaz; saldırı/hasar/HP/aksiyon state'i tek commit; 2014 kurallarıyla fixture senaryoları.

### P1 — Spell Owner
- Yukarıdaki Spell Engine şartlarını Combat Owner event'lerine bağla.
- Slot ve savaş etkileri birlikte atomik commit.
- Tüm efekt tipleri typed handler ve canonical spell records ile.

**Kabul:** büyü atımı başarılı/başarısız/iptal/tekrar/çatışma; kaynak ve combat state tutarlılığı; konsantrasyon ve alan/koşul süreleri; V4 karakter verisi round-trip.

### P2 — Ölüm Kurtarmaları
- Tüm HP yazma yollarını tek owner'a yönlendir.
- V5 tur başlangıcı ve oyun saatiyle ölüm kurtarması.
- Sonra migration ve güvenli canlı aktivasyon.

### P3 — Hikâye ve ürün kabulü
- Gerçek Gemini çağrısı; sağlayıcı hatası, timeout ve retry.
- İki veya daha fazla ayrı oyuncu hesabıyla davet linki, eşzamanlı sohbet, GM turu ve yeniden bağlanma.
- Narrator'ın kullanılmayan inventory event batch'ini tüketmediği regresyon testi.

## 8. Test tekrar politikası

Daha önce başarılı #51962828589, #51958470314, #51956195228, #51957854592 ve #51958201752 çalışmaları geçerli taban çizgisidir. Kaynak değişmedikçe bu testler tekrarlanmamalı. P0/P1 uygulamalarında ilgili testler ve CI yeni kod üzerinde yeniden çalıştırılmalıdır. İzole test başarısı canlı oyuncu kabulü yerine geçmez.

**Durum:** Bu belge kod entegrasyonu değildir; test edilmiş parçalar ile üretim entegrasyonu arasındaki gerçek sınırı ve yapılacak teknik işleri kilitler. Canlı Supabase'e değişiklik yapılmamıştır.


## 9. İlk güvenlik düzeltmesi tamamlandı (kod dalı, canlı değil)

- Eklendi: `supabase/migrations/20261226190000_v5_private_owner_rls_hardening.sql`.
- Eklendi: `tests/gm-v5-core-01a/private-owner-rls.sql`.
- `gm-v5-core-01a-ci.yml` hem ana V5 fikstürüne hem V4+S-02 karma fikstürüne migration'ı kurup RLS/yetki sözleşmesini doğrulayacak şekilde güncellendi.
- Kabul: [CI #51966162054](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51966162054) — **61/61 adım başarılı**. RLS sertleştirmesi sonrası encounter Owner akışı, NPC roster, idempotency ve eşzamanlı encounter kabulü de geçti.
- Migration tüm `gm_runtime` ve `gm_combat` iç tablolarında RLS'yi açar; client policy üretmez; anon/authenticated ve service_role için doğrudan tablo yetkisini kapalı tutar. Runtime/Combat fonksiyonlarının `postgres` sahipli SECURITY DEFINER zinciri korunur; FORCE RLS kullanılmaz.
- Bu değişiklik **yalnız GitHub dalında ve izole PostgreSQL 17 CI'da doğrulandı**. Canlı Supabase migration listesine uygulanmadı ve canlı veriye yazılmadı.

Bu ilk güvenlik sertleştirmesi, tam Combat Owner / Spell Owner entegrasyonunun yerine geçmez.


## 10. PC/NPC savaş durumunun ilk V5 Owner dilimi tamamlandı (izole kabul)

**Yeni kaynaklar**
- `supabase/migrations/20261226200000_v5_authoritative_combat_state_v1.sql`
- `tests/gm-v5-core-01a/combat-state-acceptance.sql`
- `supabase/functions/gm-v5-runtime/handler.ts`: imzalı `combat.effect.apply` Runtime komutu.
- `supabase/functions/gm-v5-combat-owner/handler.ts`: doğrulanmış etki komutunun atomik Owner RPC'sine yönlendirilmesi ve aktif encounter'da GM'ye özel savaşçı durum projeksiyonu.
- `s02/v5-encounter.js`: var olan GM karşılaşma panelinde PC/NPC HP/AC/durum görünümü ile hasar, iyileştirme, geçici can ve durum ekle/kaldır kontrolleri.

**Kapanan kurallar ve güvenceler**
- İnisiyatif commit'i encounter'ı active yaptığında PC'ler yalnız güncel S-02 GM-onaylı karakter revizyonundan, NPC'ler yalnız GM-onaylı A16.16 profilinden seed edilir.
- PC/NPC savaşçıları aynı Encounter aggregate içinde tutulur; PC'ler NPC karakter şemasına dönüştürülmez.
- Hasar çözümünde bağışıklık/direnç/kırılganlık, geçici canın önce tüketilmesi; iyileştirmenin maksimum canı aşmaması; geçici canın yalnız daha yüksek değerle değişmesi; durum ekleme/kaldırma desteklenir.
- PC HP/temp HP/conditions hem savaş durumu hem `dnd_players.character` hem güncel S-02 onaylı sheet ile aynı transaction içinde senkronlanır.
- Etkin V5 Encounter sırasında eski doğrudan HP/condition yazma yolu DB trigger'ı ile reddedilir.
- Her işlem encounter revision, GM sahipliği, room/world/campaign scope, idempotency ve digest ile korunur; event/outbox/Owner receipt tek transaction içinde yazılır.
- GM state read RPC yalnız Owner/service-role üzerinden çalışır; yanlış GM için `not_found` döndürür; sheet'in özel alanlarını oyuncu paneline sızdırmaz.
- GM panelinde hasar varsayılanı büyülü değildir; büyülü hasar ayrıca işaretlenir.

**Kabul**
- [V5 CORE-01A CI #51968199677](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51968199677) — 63/63 başarılı: ilk PC/NPC seed + atomik etki kabulü.
- [V5 CORE-01A CI #51968241089](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51968241089) — 63/63 başarılı: son getter/UI ve migration değişiklikleriyle.
- Bu iki çalışma yalnız izole PostgreSQL 17 ve otomatik UI/TypeScript sözleşme testidir; canlı migration/deploy veya gerçek çok oyunculu tarayıcı kabulü değildir.

**Bu dilimin bilinçli sınırı**
- GM paneli şu an doğrulanmış/GM adjudicated etki miktarını yazar. Genel S-02 silah saldırısı ve hasar makbuzu, otomatik d20/hasar zarı, tam 5e tur/aksiyon/tepki yönetimi, büyü kaynağı ve büyü etkilerinin atomik commit'i, ölüm kurtarmaları bu dilimin parçası değildir.
- Bu nedenle bu commit "tam D&D savaşı hazır" anlamına gelmez; ancak PC/NPC kalıcı HP/koşul durumunun tek savaş Owner'ına taşınması için ilk kabul edilmiş gerçek entegrasyondur.
- Canlı Supabase'e bu migration veya kod deploy edilmemiştir.


## 11. S-02 silah saldırısı ve hasar zar makbuzu (izole kabul)

**Yeni kaynaklar**
- `supabase/migrations/20261226210000_s02_gm_weapon_attack_receipts_v1.sql`
- `tests/gm-v5-core-01a/s02-weapon-attack-receipts.sql`
- `s02/GM_Masasi_A16_35_1_S02.html`: oyuncuya özel saldırı kartı ve retry-safe S-02 çağrısı.
- `docs/s02/GM_Masasi_A16_35_1_V5_Test.html`: kanonik A16.35.1 arayüzüyle eşitlendi.
- `supabase/functions/gm-orchestrator/handler.ts`: GM'nin yalnız doğrulanmış aktif tur/hedef/kuşanılmış silah bağlamında `SALDIRI_ISTEGI` üretmesi için anlatıcı yönergesi.
- `supabase/functions/gm-orchestrator/narrative-director-v1.contract.test.mjs`: bu marker sözleşmesi için test.

**Doğrulanan davranış**
- Marker tek bir oyuncu UUID'sine, karşılaşmadaki hedef actor_id'sine, kuşanılmış silah instanceId'sine ve normal/avantaj/dezavantaj türüne bağlıdır.
- Saldırıyı yalnız aktif turdaki oyuncu kullanabilir; başka oyuncu kendi olmayan marker'ı tüketemez.
- Saldırı hesabı güncel GM-onaylı S-02 karakter snapshot'ından özellik değiştiricisi, yeterlilik, sınıf/explicit silah yeterliliği, kuşanılmış silahın saldırı/hasar verileri ve desteklenen kuşanılmış bonuslardan türetilir.
- Hedef AC'si aktif V5 Encounter savaş durumundan alınır. Doğal 1/20, isabet/ıskalama ve kritik kontrolü sunucuda yapılır. İsabet varsa silah hasar zarı, kritikse iki kat hasar zarı atılır.
- S-02 makbuzu ve aynı GM mesajı/marker için idempotency kaydı oluşturulur; ağ retry'si yeni zar atmaz.
- Oyuncu UI'si yalnız kendi UUID'sine ait saldırı isteğini gösterir; sonuç kartı S-02 receipt değerlerini gösterir.
- Makbuz sonucu `damage_applied=false` olarak saklanır. S-02 zar servisi kendi başına HP değiştirmez; HP değişikliğinin tek sahibi V5 Combat Owner olmaya devam eder.

**Kabul**
- [V5 CORE-01A CI #51970293106](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51970293106) — **64/64 adım başarılı**.
- Başarılı adımlar arasında S-02 GM-marked weapon attack/damage receipt SQL kabulü, oyuncu UI sözleşmesi, GM Orchestrator anlatıcı sözleşmesi, Runtime/Combat Owner type-check ve önceki PC/NPC atomic combat state/RLS kabulü var.
- Saldırı SQL migration'ı yalnız V4+S-02 karma PostgreSQL fikstürüne uygulanır; bağımsız S-02'siz V5 fixture'a uygulanmaz.

**Bu dilimin sınırı**
- Bu kabul, saldırı ve hasar zarının sunucu tarafından üretilip S-02 makbuzuna bağlandığını kanıtlar; hedef HP'sine hasarın V5 Combat Owner üzerinden uygulanmasını henüz kanıtlamaz.
- Off-hand/bonus eylemi, Extra Attack/aksiyon ekonomisi, mühimmat ve gelişmiş item effect'lerinin tümü bu dilime dahil değildir.
- Canlı Supabase migration/deploy veya gerçek tarayıcı oyuncu kabulü yapılmamıştır.


## 12. S-02 oyuncu saldırısı → V5 Combat Owner → HP tek-sefer uygulama tamamlandı (izole kabul)

**Eklenen/bağlanan kaynaklar**
- `supabase/migrations/20261226220000_v5_apply_s02_weapon_attack_receipts_v1.sql`: `gm_v5_apply_s02_weapon_attack_receipt_v1` ile tüketim kaydı ve tek kullanımlık Combat Owner uygulaması.
- `supabase/functions/gm-v5-runtime/handler.ts`: oyuncu JWT'siyle `apply_attack_receipt` komutu; S-02 üyeliği, oda kapsamı ve etkin karşılaşma doğrulaması; imzalı Owner talimatı.
- `supabase/functions/gm-v5-combat-owner/handler.ts`: `player:<member_id>` aktörü, `combat.attack.receipt.apply` özel yeteneği ve receipt uygulama RPC yönlendirmesi.
- `s02/GM_Masasi_A16_35_1_S02.html`: oyuncu saldırı kartı, kalıcı receipt, sabit operation/request/idempotency kimliği, V5'e uygulama ve retry sunumu.
- `supabase/functions/_shared/gm-v5-runtime-integration.test.ts`: auth kullanıcısı ile S-02 üye kimliğinin ayrı olduğu imzalı oyuncu → Runtime → Combat Owner entegrasyon testi.
- `tests/gm-v5-core-01a/s02-weapon-attack-receipts.sql`: zar receipt'i, HP uygulaması, aynı operation retry'si, farklı operation ile ikinci tüketim reddi ve tüketim audit'i.

**Artık tek zincir olarak doğrulanan davranış**
1. GM anlatısı yalnız doğrulanmış oyuncu UUID'si, karşılaşma hedefi ve onaylı kuşanılmış silah instanceId'si için `SALDIRI_ISTEGI` marker'ı verir.
2. Oyuncu yalnız kendi marker'ını S-02 RPC üzerinden kullanır. Saldırı bonusu, hedef AC, d20, isabet/kritik ve silah hasar zarı sunucuda, GM onaylı sheet/weapon snapshot ve V5 encounter state üzerinden hesaplanır.
3. S-02 receipt'i kendi başına HP değiştirmez. Oyuncu yalnız receipt_id, encounter_id ve beklenen encounter revision'ı kendi JWT'siyle V5 Runtime'a gönderir.
4. Runtime oyuncunun S-02 oda üyeliğini bulur; user JWT kimliğini ve member_id'yi ayırır; sadece bu receipt kimliğini içeren imzalı Owner talimatı üretir.
5. Combat Owner, player aktörünü ve özel capability'yi attestation içinde doğrular. DB uygulaması `gm_s02.bindings.user_id`, member_id, tüketilmiş receipt, request/receipt eşleşmesi, güncel sheet revision, aktif encounter/tur, saldıranın karşılaşma üyeliği ve hedefi kontrol eder.
6. Hasar miktarı istemciden alınmaz; S-02 receipt'inden okunur ve mevcut Combat Owner hasar hattına verilir. Direnç/bağışıklık/kırılganlık ve geçici can kuralları uygulanır; oyuncu HP, karakter kaydı, S-02 onaylı sheet ve savaşçı state'i tek transaction'da güncellenir.
7. Receipt ilk kez tek operation ile tüketilir; aynı operation tekrarında önceki sonuç duplicate olarak döner; başka operation aynı receipt'i tüketmeye çalışırsa conflict alır ve ikinci hasar yazılmaz.

**Kabul**
- [V5 CORE-01A CI #51972601173](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51972601173) — **64/64 adım başarılı**.
- Başarıya dahil: GM UI contract, Runtime → Combat Owner signed integration tests, PostgreSQL 17 V4+S-02+V5 karışık fixture migration'ları, RLS hardening, PC/NPC state ve atomic effect kabulü, GM-marked S-02 weapon attack receipt ve receipt→Combat Owner→HP uygulama senaryosu, duplicate retry ve ikinci tüketim reddi.
- Aynı dalda Deno entegrasyon testleri oyuncu user JWT'si ile S-02 member ID'sinin doğru ayrı bağlandığını, Owner imzasının yalnız receipt payload taşıdığını doğrular; sahte `damage_total` alanı Runtime tarafından auth çağrısından önce reddedilir.

**Sınırlar**
- Bu, ana el/kuşanılmış menzilli silah için ilk saldırı hattıdır. Temel Attack Action tüketimi ve GM kontrollü tur ilerletme artık V5 turn owner içindedir; ancak Fighter/Barbarian/Paladin/Ranger/Monk Extra Attack sayıları, Thirsting Blade, ikinci el/bonus saldırısı, bonus-action/reaction eylemleri, hareket/movement owner, mühimmat tüketimi ve bütün item bonus kombinasyonları henüz tamamlanmamıştır.
- Bu kabul izole PostgreSQL 17 ve otomatik UI/Runtime testidir; gerçek tarayıcıda çok oyunculu oyuncu kabulü değildir.
- Migration'lar ve Edge Function değişiklikleri canlı Supabase'e deploy edilmedi; canlı odalarda yeni saldırı zinciri etkin değildir.


## 13. V5 temel tur ekonomisi ve GM kontrollü sıra ilerletme (izole kabul)

**Eklenen kaynaklar**
- `supabase/migrations/20261226230000_v5_turn_economy_and_advance_v1.sql`
- `supabase/functions/gm-v5-runtime/handler.ts`: GM-only imzalı `advance_turn` komutu.
- `supabase/functions/gm-v5-combat-owner/handler.ts`: `combat.turn.advance` capability doğrulaması ve Owner dispatch.
- `s02/v5-encounter.js` ve `docs/s02/v5-encounter.js`: GM panelindeki “Sıradaki Tura Geç” denetimi.
- `tests/gm-v5-core-01a/s02-weapon-attack-receipts.sql`: saldırı eylemi tüketimi, ikinci saldırı reddi ve tur devri kabulü.
- `supabase/functions/_shared/gm-v5-runtime-integration.test.ts`: GM JWT → Runtime imzası → Combat Owner tur devri ve client-supplied actor/order alanlarının reddi.

**Doğrulanan davranış**
1. Aktif karşılaşma başladığında mevcut inisiyatif sırasından sunucu tarafında `turn_economy` kaydı oluşturulur: round, turn_index, current actor, Attack Action durumu, bonus action, reaction ve movement alanları.
2. S-02 silah saldırısı aynı turdaki ana eylemi tek transaction içinde tüketir. Kullanılmış eylemle yeni GM marker verilse dahi ikinci ana saldırı zarı üretilemez; HP uygulama sınırında da aynı eylem tekrar tüketilemez.
3. GM panelindeki tur düğmesi sadece `encounter_id` ve beklenen revizyonu yollar. Oyuncu sırası, yeni actor ve round istemciden alınmaz.
4. Runtime GM oda üyeliğini/oda kapsamını doğrular ve `combat.turn.advance` Owner talimatını imzalar. Combat Owner ayrı `combat.turn.advance` capability'sini doğrular.
5. Owner veritabanında sıradaki aktörü inisiyatif sırasından bulur, son aktörden sonra round'u artırır, encounter revision'ını yükseltir ve yeni tur bütçesini sıfırlar. Domain event, transactional outbox ve Owner receipt aynı transaction içinde yazılır.
6. Aynı turn-advance operation tekrar gönderildiğinde duplicate döner; sıra ikinci kez ilerlemez.

**Kabul**
- [V5 CORE-01A CI #51975276932](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51975276932) — **64/64 adım başarılı**.
- Kabul, UI sözleşmesi, Deno Runtime/Owner imza testi ve karışık V4+S-02+V5 PostgreSQL 17 fixture içinde S-02 saldırı receipt'i → HP commit → Attack Action tüketimi → ikinci saldırı reddi → GM turn advance → yeni tur haklarının resetlenmesi → aynı advance isteğinin duplicate dönmesini kapsar.
- Bu CI izole kabuldir; canlı Supabase migration veya Edge Function deploy değildir.

**Henüz tamamlanmayan 2014 tur/eylem kuralları**
- Extra Attack sınıf/seviye kırılımları (Fighter 5/11/20; Barbarian, Paladin, Ranger, Monk 5 vb.) ve Warlock Thirsting Blade.
- Çift silah dövüşü ve bonus-action attack; bonus-action büyü/özellik tüketimi.
- Reaction bütçesi ve tetikleyici olaylar (ör. fırsat saldırısı).
- Hareket hızı, hareket tüketimi, zor arazi ve konum sahibi Mekân Motoru ile ortak hareket çözümü.
- Büyülerin eylem türü, action/bonus/reaction, spell slot/pact slot ve Combat Owner HP/koşul işlemiyle atomik commit.
- Oyuncunun kendi turunu güvenli bitirmesi veya GM'nin onayıyla turu devretmesi için tam multiplayer UX kabulü.

**Canlı durum**
- Bu migration ve Runtime/Combat Owner kaynakları üretim Supabase projesine henüz uygulanmadı/dağıtılmadı. Canlıda eski Runtime/Owner sürümleri bulunduğundan bu dalın tur/attack özellikleri üretim odalarında henüz kullanılamaz.
