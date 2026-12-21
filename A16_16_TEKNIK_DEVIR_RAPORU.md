# GM Masası A16.16 – Ortak Savaşçı / Hedef Motoru (Yeni Cloud Tek Atış Paketi)

Hazırlayan: Yeni Cloud (tek teslimat) · Alıcı: Ana Geliştirici Kamil · Referans uygulama: A16.15 (`01_A16_15_REFERANS_UYGULAMA.html`, SHA-256 `9f23a9848b608140a8f8f511e6f32a92866f2f07581299512bcce5c2ae69e764`)

> **Tek cümlelik durum:** Saf mekanik motor ve A16.15 adapter'ı **tamamlandı ve 103 otomatik testle doğrulandı**; Supabase SQL'i **yazıldı ama DB sözleşmesi doğrulanamadığı için bilerek DAĞITILAMAZ (PROPOSED / NOT DEPLOYABLE) bırakıldı**; gerçek Postgres, gerçek Supabase, gerçek tarayıcı ve resmi ajv-2020 doğrulaması **bu ortamda yapılamadı** ve yapılmış gibi gösterilmedi.

## 1. Görevin amacı

A16.15'teki oyuncu karakteri + eşya motoru korunurken, GM'in seçtiği `npc:<slug>` hedefinin Can, Geçici Can, direnç/bağışıklık/zaafiyet, durum, etkin etki ve sürelerinin **oyuncu motoruyla aynı mekanik kurallarla**, **kalıcı ve idempotent** güncellenebilmesi; bunun A16.16'da doğrudan entegre edilebilir bir modül paketi olarak sunulması (çalışan motor, A16.15 adapter'ı, güvenli migration, otomatik testler, indirilebilir ZIP).

## 2. Mevcut durum

| Bileşen | Durum | Kanıt |
|---------|-------|-------|
| `combatant-engine.v1.js` (saf çekirdek) | **Tamam, çalışıyor** | 103 testin tamamı geçti; tarayıcı benzeri UMD yükleme testi (vm) |
| `combatant-a16-adapter.v1.js` | **Tamam, çalışıyor** (bellek içi RPC modeline karşı) | kabul F/G testleri, regresyon, demo |
| JSON şemalar (combatant, event) + örnekler + altın vektörler | **Tamam** (5 geriye uyumlu revizyon, bkz. §6) | şema testleri, 9.000 mutasyonlu diferansiyel fuzz |
| SQL migration | **TASLAK — DAĞITILAMAZ** | GUARD; yer tutucular fail-closed; `[DOĞRULA-1..5]` |
| SQL gerçek doğrulaması (parse/plan/çalıştırma) | **YAPILAMADI** | ortamda Postgres yok |
| Resmi JSON Schema 2020-12 (ajv) | **YAPILAMADI** (alt küme doğrulayıcı kullanıldı) | ortamda yalnızca ajv 6.x |
| Gerçek Supabase / tarayıcı | **YAPILMADI** | ağ kapalı; canlıya yazılmadı |
| A16.15 HTML | **DEĞİŞTİRİLMEDİ** | — |

## 3. Kapsam ve sınırlar

**Kapsam içi:** savaşçı veri modeli ve doğrulama; hasar/iyileştirme/Geçici Can/durum/etki uygulama; süre (oyun saati, round, aktörün tur başı/sonu, olay, kalıcı/elle); koşul bağışıklığı; kurtarmayla biten durumlar (zar atmadan, bekleyen kurtarma bildirimiyle); eventId idempotency, `actionRunId` tekrar koruması, optimistic concurrency; targetRef çözümleme; savaş sırası eşleme (salt okunur); A16.15 sonuç köprüsü; SQL taslağı + rollback + doğrulama betiği; testler.

**Bilerek kapsam dışı (görev emri):** düşman yapay zekâsı/taktik; initiative/turn yöneticisi (`gm_memory.combat` tek otorite); canavar kataloğu üretimi (hiçbir D&D verisi uydurulmadı); harita/grid/görüş/AoE; `research/spell-library` ve PR #2; UI; A16.15 ve A16.10–A16.14 dosyaları; canlı Supabase.

**Motorun bilerek yapmadıkları:** zar atmaz (kurtarma `bekleyen` olarak bildirilir); ölüm kurtarmalarını yönetmez (`death_saves` politikası bilinçsiz + not üretir); dinlenme/şafak kaynak sıfırlamalarını otomatikleştirmez; `movement/attacked/spell_cast` bitiş tetiklerini üretmez (yalnızca `effect_expired` ile dışarıdan sonlandırılır).

## 4. Teknik bulgular

1. **Hasar algoritması** `resolveIncomingDamageEvents` içinde: bağışıklık → 0; direnç (tüm hasar / tür / büyüsüz) yarıya (aşağı); zaafiyet ×2; direnç+zaafiyet iptal; Geçici Can önce. Motor bunu **birebir** uygular; eşitlik, A16.15 fonksiyonunun *kendisiyle* kanıtlandı (§8–9).
2. **A16.15 kaynaklı bir tuhaflık (karar gerekir):** `nonmagical` direnci, hasar *türüne bakmadan* büyüsüz işaretli her hasara uygulanır (5e'de yalnızca ezme/delme/kesme için). Motor **aynı davranışı** taşır (parite gereği). Savaşçılarda yanlış sonuç istenmezse tek satırlık bir kısıtla düzeltilebilir; bu A16.15 oyuncu motoruyla farkı da doğurur → Kamil karar vermeli.
3. **`inventoryDurationSeconds` yalnızca saat/dakika/saniye** ayrıştırır; **"1 tur", "1 gün" → 0** (A16.15'te "süre GM tarafından yönetilir" olur). Adapter süre metnini kendisi ayrıştırır (tur→round, gün→86 400 sn).
4. **Dış hedefte `apply_effect`:** A16.15 `outcome: null` ve "GM savaş kaydında yönetilmeli" metni döndürür. Adapter bu durum için outcome üretir (`buildOutcomeFromAction`).
5. **Oturum/RPC desenleri** (A16.15 kaynağından doğrulandı): üye RPC'leri `p_room_code`+`p_invite_key`+`p_member_id`; GM RPC'leri `p_room_code`+`p_gm_key`; `dnd_get_snapshot` yalnızca kod+davet anahtarı. Snapshot: `room.{room_code,room_name,turn_no,gm_memory,world_state}`, `players[].{id,role,display_name,character}`. **Veritabanı şeması kaynak kodundan çıkarılamaz.**
6. **Şema eksikleri** (R1–R5): bileşik sonuç ve `apply_effect` için olay türü yok; round eşiği saklanamıyor; yinelenen eylem için bağ alanı yok; kurtarma bonusu üst sınırı yüksek-CR canavara dar.
7. **Yapım sırasında yakalanıp düzeltilen hatalar** (kanıt olarak): (a) bileşik eylemin yeniden gönderilmesinde yerel motor kayıt-güncel + aynı eventId nedeniyle `RESULT_INVALID` veriyor, sunucunun `already_applied` yanıtına ulaşılamıyordu → **probe** mekanizması (`tests/15_regression_replay.test.js`); (b) SQL'de NULL karşılaştırması ve AND/OR değerlendirme sırası nedeniyle doğrulamanın sessizce geçebileceği yerler → `is distinct from`/`CASE`; (c) SQL statik aracının bir fonksiyonun `search_path` eksikliğini sonraki fonksiyonun başlığından saymasından kaynaklanan hata → mutasyon testiyle yakalandı ve düzeltildi.

## 5. Yapılan değişiklikler

Yeni dosyalar (A16.15'e **dokunulmadı**):

| Yol | İçerik |
|-----|--------|
| `src/combatant-engine.v1.js` | Saf mekanik çekirdek (UMD) |
| `src/combatant-a16-adapter.v1.js` | RPC enjekte adapter, targetRef, savaş sırası eşleme, outcome köprüsü, saat olayı planı |
| `schemas/*.schema.json`, `schemas/original/` | Revize ve orijinal şemalar |
| `examples/` | Örnek kayıt/olaylar + `integration/demo-node.js` |
| `fixtures/damage-parity-golden.v1.json`, `reference/` | A16.15'ten üretilmiş 561 altın hasar vektörü; birebir fonksiyon alıntıları + SHA-256 manifest |
| `supabase/proposed/` | **PROPOSED** migration, rollback, scratch doğrulama betiği |
| `tests/`, `tools/`, `test-output/` | 103 test, yardımcılar, SQL statik inceleme aracı, **gerçek çıktılar** |
| `docs/` | Bu rapor, entegrasyon rehberi, şema revizyonları, DB doğrulama listesi, güvenlik/migrasyon/rollback, kabul matrisi |

**Mimari kararlar** (görev emrindeki kesin kararlara sadık): savaş sırası alanları savaşçı kaydında yoktur (şema, motor ve sunucu reddeder); oyuncu karakteri kopyalanmaz (`actorId` yalnızca `npc:<slug>`); lore NPC otomatik savaşçı olmaz; `hostile` yalnızca açık `disposition` değerinden gelir; hedef adı kimlik değildir; bileşik sonuç tek olay/tek ledger kaydı/tek revizyon artışıdır.

## 6. Veri ve şema uyumluluğu

Orijinal şemalar `schemas/original/`'da aynen durur; revizyonlar **program ile doğrulanan** sınırlı fark kümesidir (detay: `docs/SEMA_REVIZYONLARI.md`):

* **R1** (toplamsal) olay türleri `damage_and_condition`, `effect_applied` · **R2** (toplamsal) `duration.expiresAtRound` · **R3** (yalnızca tanımsız payload'lı türlerde sıkılaştırma) `turn_*`, `saving_throw_resolved`, `effect_expired` payload'ları · **R4** (toplamsal) `actionRunId` · **R5** (gevşetme) kurtarma bonusu üst sınırı 15→20 (**kaynak kitap yeniden doğrulanmadı**).
* Orijinal şemaya göre geçerli kayıt ve 3 örnek olay revize şemada geçerlidir (test).
* Şemanın ifade edemediği alanlar-arası kurallar (`current ≤ maximum`, kayıt kimliği benzersizliği) motor ve sunucu çekirdeğindedir; test #05 bunu gösterir.

## 7. Otomasyon ve olay modeli

**14 olay türü:** `damage`, `damage_and_condition`, `healing`, `temporary_hp`, `condition_add`, `condition_remove`, `effect_applied`, `saving_throw_resolved`, `turn_started`, `turn_ended`, `round_started`, `time_advanced`, `effect_expired`, `combat_ended`.

**Süre kuralları (belgelenmiş karar noktaları):**

* `seconds`: `expiresAtGameTimeSeconds = olay anı + amount`; **her olayda** (olay zamanıyla, cihaz saatiyle değil) tembel süpürülür.
* `rounds` + `turn_started/turn_ended` + `endActorId`: "**sonraki tur**" semantiği — şu an sırası olan aktörün kendi turu sayılmaz; yalnızca `endActorId` eşleşen olay bitirir. Sıra bilgisi yoksa **daha uzun süren** tarafta güvenli varsayım yapılır ve not düşülür.
* `rounds` + bitiş olayı yok / `round_ended`: `uygulama round'u + amount` eşiğinde `round_started` ile biter.
* `until_event`: eşleşen olay (aktör eşleşmesi gerekiyorsa) bitirir. `endTiming` v1'de bilgilendiricidir.
* `combat_ended`: `until_event(combat_ended)` biter; kalan `rounds` süreleri **kalan round × 6 sn** olarak oyun saatine çevrilir (A16.15'in "1 tur = 6 sn" kuralıyla uyumlu).
* Kurtarmayla biten durum: ability/DC/zamanlama/tekrar/başarıda-sona-erme saklanır; ilgili olayda **bekleyen kurtarma** bildirilir; zar atılmaz; sonuç `saving_throw_resolved` ile gelir (DC/yetenek uyuşmazlığı ve tutarsız `success` reddedilir). Aynı olayda hem süre bitişi hem kurtarma varsa bitiş kazanır.
* Sıfır Can: `zeroHpPolicy` ∈ {`dead`,`unconscious`,`defeated`,`death_saves`,`manual`} **açıkça** kayıtta; `manual` otomatik ölüm varsaymaz (`needsGmDecision`). Ölü hedef iyileştirilmez; iyileştirme bilinçsiz/yenik hedefi uyandırır.

**İdempotency katmanları:** (1) `(oda, eventId)`; (2) `(oda, actionRunId|tür|hedef|ayırt edici)` — bileşik olay iki anahtarı birden kaydeder; (3) revizyon (optimistic); (4) tek transaction. **Saat olayları** snapshot farkından deterministik `eventId` ile üretilir (çok istemcide tekrar sunucuda engellenir).

## 8. Kaynak ve kanıt

* A16.15 referansı: SHA-256 yukarıda; manifest dosya özetleri paketle gelen `10_DOSYA_SHA256_MANIFESTI.txt` ile **doğrulandı**.
* `reference/a1615-excerpts.js`: `resolveIncomingDamageEvents`, `inventoryApplyResolvedOutcome`, `conditionAliasMatch`, `normalizeFeatSearch`, `inventorySlug`, `clamp` — HTML'den **otomatik ve birebir** kopyalandı; her alıntının SHA-256'sı `a1615-excerpts.manifest.json`'da; test bu bütünlüğü her çalıştırmada doğrular.
* Parite kanıtı üç bağımsız yolla: **561 altın vektör** (gerçek A16.15 fonksiyonundan üretildi), **4.000 rastgele canlı karşılaştırma** (alıntı fonksiyonla), **3.000 rastgele oyuncu-gölgesi** (`inventoryApplyResolvedOutcome` ile Can/Geçici Can eşitliği).
* Test kodları ve **gerçek çıktılar:** `test-output/` (spec raporu, SQL inceleme, demo, ortam, atlanan resmi ajv).

## 9. Test ve doğrulama (dört başlık AYRI raporlanır)

**9.1 Saf motor ve adapter — YAPILDI.** `node --test`: **103 test, 103 geçti, 0 kaldı, 0 atlandı** (Node v22.24.0). 50 maddelik kabul matrisinin tamamı (+1 ek alt madde) her biri en az bir (çoğu çok vektörlü) testle: `docs/KABUL_MATRISI_50_MADDE.md`. Ek: saflık (girdi dondurulur; `Date.now`/`Math.random` çağrılırsa test patlar), yasaklı API taraması, UMD tarayıcı-benzeri yükleme, 1.000 olaylık determinizm, demo.

**9.2 JSON Schema doğrulaması — KISMEN.** Ortamda 2020-12 destekli resmi doğrulayıcı yok (yalnızca ajv 6.15 → draft-07; ağ kapalı). Bunun yerine **şemaların kullandığı anahtar sözcükleri uygulayan alt küme doğrulayıcı** yazıldı (bilinmeyen sözcükte hata verir; her anahtar sözcük olumlu/olumsuz vektörle öz-sınandı). Şema ↔ motor doğrulayıcısı **9.000 tohumlu mutasyonla** diferansiyel karşılaştırıldı (kayıt 5.000, olay 4.000; 14 olay türünün tamamı; tek istisna: şemanın ifade edemediği alanlar-arası kurallar). **Resmi ajv ile doğrulama için hazır betik var (`npm run test:schema:ajv`) ama ÇALIŞTIRILAMADI** (çıktı: ATLANDI, çıkış kodu 3).

**9.3 Veritabanı migration doğrulaması — YAPILAMADI (blokaj).** Postgres/psql/pglast/sqlglot yok; gerçek şema dosyaları pakette yok. Yapılanlar yalnızca: SQL'in **statik yapısal incelemesi** (21 denetim: dolar-tırnak/parantez/if-loop dengesi, `search_path`, REVOKE/GRANT, RLS, yıkıcı komut yokluğu, yetki-önce sırası, doğrulanmamış tablolara başvuru yokluğu, yer tutucuların fail-closed olması…) ve aracın boş olmadığını kanıtlayan **17 mutasyon testi** (bilerek bozulan SQL'de araç hata verir). Bu bir Postgres ayrıştırması/planlaması **değildir**. Hazır `verify_room_combatants_v1.sql` scratch DB'de çalıştırılmalı; **çalıştırılmadı.**

**9.4 RPC yetkilendirme incelemesi — KISMEN.** Tasarım incelemesi + statik denetim + bellek içi **referans model** testleri (oda izolasyonu, yanlış/başka oda anahtarı, üye/GM ayrımı, GM-only olay türleri, kaynak kimliği, statik alan değişmezliği, Can yönü, idempotency, stale revizyon, atomiklik, 6 eşzamanlı olay). **Model SQL değildir**; kanıt "mantık tasarımı doğru ve test edilebilir" düzeyindedir, "dağıtılmış SQL doğru" düzeyinde değil. Gerçek oda/üye/GM çözümlemesi doğrulanamadı.

## 10. Riskler ve açık sorunlar

1. **BLOKAJ — DB sözleşmesi:** `dnd_rooms` PK tipi/adı, davet/GM anahtarı saklama biçimi, üyelik tablosu, rol modeli, mevcut EXECUTE yetkileri doğrulanmadı (`docs/DB_SOZLESMESI_DOGRULAMA_LISTESI.md`). Doğrulanana dek adapter gerçek Supabase'e karşı çalışmaz.
2. **Güven modeli:** sunucu istemcinin hesapladığı sonucu *doğrular ama yeniden hesaplamaz*; kötü niyetli üye yön-tutarlı sınırlar içinde Can'ı manipüle edebilir (A16.15 `dnd_save_character_v3` güven seviyesiyle aynı). Sertleştirme: SQL'de hasar çözümü.
3. **Host çevrimdışı/yenileme:** önceki snapshot kaybolursa o aralıktaki tur/round olayları üretilmez (oyun-saati süreleri sonraki olayda düzelir). Öneri: host son işlenen snapshot'ı `sessionStorage`'da saklasın.
4. **A16.15 `nonmagical` tuhaflığı** (§4-2) savaşçılara taşındı; karar bekliyor.
5. **R5** kurtarma bonusu sınırı gerçek katalog verisiyle teyit edilmeli.
6. **Resmi ajv-2020, gerçek Postgres, gerçek tarayıcı, gerçek Supabase** testi yok.
7. Ledger büyüme/bekletme politikası yok; `lower()` JS↔PG ASCII-dışı farkı (yalnızca ek koruma katmanını etkiler).
8. Yumuşak silme: sert purge yok.
9. Testler ve referans model aynı yazarın ürünüdür; bağımsız gözden geçirme (özellikle SQL) önerilir.

## 11. GitHub ve teslimat bilgileri

* GitHub değişikliği, commit veya PR **yapılmadı**; `research/spell-library` ve PR #2'ye dokunulmadı.
* Tek indirilebilir ZIP: `GM_MASASI_A16_16_ORTAK_SAVASCI_MOTORU.zip` (içindeki dosyaların özetleri `SHA256SUMS.txt`'te; ZIP'in kendi özeti teslim mesajında).
* A16.15 HTML ve A16.10–A16.14 dosyaları değiştirilmedi; canlı Supabase'e hiçbir bağlantı kurulmadı.

## 12. Ana geliştiriciden beklenenler

1. **DB sözleşmesini kapat** (§10-1): gerçek SQL/şema dosyalarını sağla veya `docs/DB_SOZLESMESI_DOGRULAMA_LISTESI.md` sorgularını çalıştırıp sonucu ilet; yer tutucu gövdeleri gerçek doğrulamayla doldur.
2. Scratch Postgres'te `verify_room_combatants_v1.sql`'i çalıştır; sonucu raporla.
3. `nonmagical` davranışı (§4-2) ve R5 sınırı (§6) için karar/teyit.
4. İstenirse `tests/schema-official-ajv.optional.js`'i ajv kurulu ortamda çalıştır.

## 13. Entegrasyon adımları

Ayrıntı ve kod parçacıkları: `docs/ENTEGRASYON_REHBERI.md`. Özet: (a) iki betiği ana HTML'e ekle; (b) `createAdapter` ile A16.15 `rpc` ve `session`'ını bağla; (c) hedef seçiminde `targetRef` üret, `resolveInventoryStructuredAction` sonucunu `buildOutcomeFromAction` + `routeOutcome` ile dış hedefe yönlendir (oyuncu yolu değişmez); (d) host istemcisinde snapshot değişiminde `dispatchClockEvents`; bekleyen kurtarmaları GM'e sun; (e) GM paneline `createCombatantRecord` + `upsertCombatant`, `proposeOrderEntry`/`linkCombatOrder`/`checkCombatStartRules` ile savaş sırası uyarıları.

## 14. Sonraki işlem (öneri)

A16.16: DB doğrulama → staging dağıtımı → adapter entegrasyonu → GM paneli (UI bu pakette kapsam dışıydı). A16.17: sunucu tarafı hasar yeniden hesabı (güven modeli sertleştirme), host için kalıcı saat işaretçisi, ledger bekletme, isteğe bağlı sert purge.

## 15. Değişmez çalışma kuralları

* A16.10–A16.15 geri dönüş noktaları korunur; A16.15 HTML değiştirilmedi.
* `gm_memory.combat` tek initiative/turn otoritesidir; savaşçı deposu onu ikinci kez sahiplenmez.
* Oyuncu karakterleri `dnd_players.character` / `dnd_save_character_v3` akışında kalır.
* Test edilmemiş tarayıcı/Supabase/Postgres/ajv-2020 kapsamı **başarılı gösterilmedi**; SQL **dağıtılabilir olarak işaretlenmedi**.
* Canlı veri değişikliği, PR birleştirme veya migration uygulama yapılmadı.
* D&D verisi uydurulmadı; eksik stat verisi kurucu tarafından reddedilir.
