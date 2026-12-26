# GM Masası V5 — Tam Entegrasyon ve Canlı Doğrulama Durumu

**Tarih:** 26 Aralık 2026  
**Entegrasyon dalı:** `feature/v5-full-integration-20261226`  
**Ana Supabase projesi:** `bfngnzjgozrlpaavlhjk`

## 1. Entegrasyon kapsamı

Aynı V5 entegrasyon dalında ve aynı A16.35.1 oyuncu arayüzünde aşağıdaki mevcut motorlar bir araya getirildi:

- Hikâye Motoru NE V2; Sahne Anlatıcısı/Anlatı Yönetmeni V1; NPC Personality V1.
- GM Context, Gemini Orchestrator ve imzalı V5 Runtime Narrative Bridge.
- S-02 oda kimliği, oyuncu sohbeti, idempotent chat receipt ve Runtime üyelik doğrulaması.
- V5 Core 01A karşılaşma kaydı, Combat Owner, aktif karşılaşma okuması ve GM onaylı NPC savaş profilleri.
- S-02 oyuncu/NPC inisiyatif makbuzları ve atomik karma sıra kaydı.
- A16.16 Ortak Savaşçı Motoru doğrulama kaynağı; Edge paketi kopyası kanonik kaynakla CI'da birebir karşılaştırılıyor.
- Deterministik Sahne/Mekân Motoru v1.0.0: Orman, Mağara, Han, Zindan; JSON saklama/yükleme, SVG çizimi ve harita varlık işlemleri.
- S-02 üzerinden oda kapsamlı kalıcı sahne deposu, GM-only yazım, çok oyunculu okuma, revizyon geçmişi ve idempotent kayıt.
- A16.35.1 üzerinde Sahne sekmesi; GM sahne üretir, varlık ekler/taşır/siler ve kaydeder. Diğer oda üyeleri aynı sahneyi okuyup eşitlenmiş hâlde görür.
- V5 karşılaşma/inisiyatif paneli, S-02 sohbeti ve Sahne sekmesi aynı normal oyun arayüzündedir; ayrı demo ürünleri değildir.

### Açık mekanik sınırı

V5 Combat Owner karşılaşma ve inisiyatif bütünlüğünü yönetiyor; A16.16 doğrulayıcı ortak savaşçı veri sözleşmesinin parçası. Bununla birlikte tam saldırı/hasar/HP/hareket/koşul/konsantrasyon/ölüm kurtarması çözüm zinciri henüz uçtan uca tamamlanmış sayılmaz. Bu mekanikleri GM AI'ya bırakmak yerine deterministik Combat/Map/Spell sahip motorlarına bağlamak gerekiyor.

## 2. GitHub CI kanıtı

- Dondurulmuş main baseline: `af221315ac5b46b9033eeb142b75cf189801c6f8`; main henüz değiştirilmedi.
- V5 bütünleşik dal: `feature/v5-full-integration-20261226`.
- **CI #51946016681 — PASS:** V5 Narrative + Combat/Initiative entegrasyonu, varsayılan etkinleştirme ve legacy Orchestrator regresyonları.
- **CI #51946488994 — PASS:** Runtime/Context/Orchestrator CORS, yerel `Origin: null`, JWT ve servis-rolü güvenlik kontrolleri.
- **CI #51947583874 — PASS:** Deterministik Scene Engine regressions ve S-02 GM-only kalıcı sahne kayıt kabulü; PostgreSQL 17 karma V4+S-02 fixture.
- **CI #51948469181 — PASS:** Son A16.35.1 V5 Scene tab UI sözleşmesi; 16/16 UI sözleşme testi geçti.
- Önceki Narrative Bridge CI #51939340857: 49/49 adım ve hikâye test grubu 87/87 PASS.

CI'da doğrulanan başlıca davranışlar: deterministik sahne üretimi, dört mekân türü, JSON round-trip, varlık sınırları/validasyonu, oda üyeliği, GM-only sahne yazımı, revizyon çakışması, aynı istek kimliğiyle replay, Runtime imzası, NPC initiative receipts, atomik sıra, V4 RPC regresyonu ve eşzamanlı karşılaşma oluşturma.

**Test sınırı:** Bunlar GitHub-hosted CI ve PostgreSQL 17 kabul senaryolarıdır. Canlı Gemini modeli ve gerçek tarayıcıda iki fiziksel oyunculu E2E testi henüz PASS değildir.

## 3. Ana Supabase'e uygulanmış migration grupları

### Narrative / S-02
- `v5_narrative_runtime_key_registry`
- `v5_narrative_runtime_key_rpc_bridge`
- `ne_v2_atomic_scene_projection_v1`
- `gm_v4_receipt_safe_readback_v1`
- `s02_v5_narrative_runtime_bridge`
- `s02_chat_request_idempotency_v1`

### V5 Combat / Initiative
- `v5_core_01a_encounter_shell`
- `v5_core_01a_public_rpc_bridge`
- `v5_core_01a_active_encounter_read`
- `v5_core_01a_read_only_room_scope`
- `s02_gm_initiative_receipt_read_v1`
- `v5_core_01a_active_scene_npc_roster`
- `v5_npc_combat_profiles_and_initiative_receipts`
- `v5_authoritative_initiative_commit`

### Runtime signer
- `v5_runtime_signing_key_vault`

### Scene / Map
- `s02_scene_engine_storage_v1`
- `s02_scene_storage_entity_validation_fix`

Scene storage tabloları: `gm_scene.room_scenes`, `gm_scene.scene_revision_events`, `gm_scene.scene_write_receipts`. RPC'ler: `s02_scene_read_v1`, `s02_scene_save_v1`.

## 4. İmza anahtarı ve erişim güvenliği

- Ed25519 Runtime anahtar çifti üretildi.
- Private JWK, Supabase Vault'ta `gm_v5_runtime_private_jwk` adıyla saklanıyor.
- Public key `gm_combat.trusted_runtime_keys` içinde `gm-v5-runtime-ed25519-20261226`, `active`.
- `gm_v5_read_runtime_private_jwk_v1()` sadece `service_role` tarafından çağrılabilir; authenticated role EXECUTE izni yok.
- Runtime, özel ortam değişkeni yoksa private JWK'yi bu dar Vault RPC'sinden okur.
- Sahne tablolarına authenticated doğrudan SELECT/INSERT yetkisi yok. S-02 doğrulamalı RPC oda üyesini kontrol eder; sahne kaydı ayrıca GM key ister.
- Runtime, Context, Orchestrator ve Combat Owner Edge Functions JWT doğrulaması açık dağıtıldı.

## 5. Canlı Edge Function sürümleri

Ana Supabase'te son doğrulanan durum:

| Function | Sürüm | Durum | JWT |
|---|---:|---|---|
| `gm-v5-runtime` | v3 | ACTIVE | Açık |
| `gm-context` | v3 | ACTIVE | Açık |
| `gm-orchestrator` | v3 | ACTIVE | Açık |
| `gm-v5-combat-owner` | v2 | ACTIVE | Açık |

Runtime/Context/Orchestrator V3; Vault signer fallback, varsayılan V5 enablement, açık kill-switch ve `Origin: null` CORS desteğini içerir. Combat Owner V2 karşılaşma/NPC initiative kaynaklarıyla dağıtıldı.

## 6. Arayüz ve yayın

Kaynak arayüz: `s02/GM_Masasi_A16_35_1_S02.html`.  
Entegre test kopyası: `docs/s02/GM_Masasi_A16_35_1_V5_Test.html`.  
Sahne motoru asset'i: `gm_scene/gm_scene_engine.js` ve `docs/gm_scene/gm_scene_engine.js`.

Test kopyası S-02 sohbeti, V5 karşılaşma/inisiyatif paneli ve aynı A16.35.1 görünümü içindeki Sahne sekmesini birlikte içerir. HTML yalnızca tarayıcıda kullanılabilen Supabase publishable key taşır; private signer, service-role veya Gemini secret içermez.

GitHub Pages otomatik açma denemesi GitHub App site oluşturma yetkisi olmadığı için başarısız oldu. jsDelivr CDN URL'si aday yayın adresi olarak dosyalara yazıldı; dışarıdan tarayıcı erişimi bu bağlantı üzerinden henüz doğrulanmadı. Bu sebeple kalıcı public website yayımlandı denmiyor.

## 7. Henüz tamamlanmamış işler / gerçek E2E blokları

- **Gemini gerçek turu:** Orchestrator `GEMINI_API_KEY` gerektirir. Edge Function Secrets içinde mevcut olup olmadığı bu bağlantının yetkileriyle okunamıyor. Anahtarın tarayıcıya/GitHub dosyasına/sohbete konulması yasaktır; Supabase Dashboard > Edge Functions > Secrets tarafında bulunmalıdır. Bu anahtar doğrulanmadan gerçek Gemini turu PASS sayılamaz.
- **Gerçek çok oyunculu tarayıcı kabulü:** İki ayrı oyuncu oturumu ve GM ile canlı test henüz yapılmadı. CI mock/provider testleri bunun yerine geçmez.
- **Tam Combat çözümü:** Karşılaşma ve initiative katmanı var. Saldırı, hasar, HP, hareket, koşul, reaction ve konsantrasyon işlemlerinin tamamı Combat/Map Owner akışında henüz doğrulanmış değil. Death Saves paneli eklendi; V5 tur-olay tetikleyicisi ve bütün HP yazma yolları entegrasyonu bekliyor.
- **Spell Engine:** Kanonik 2014 büyü kataloğu/araştırması var; V5 Spell Owner/Runtime resolver ve UI/receipt bağlantısı bu bütünleşik dalda tamamlanmış değil.
- **Lore Weaver, LoreMap ve Loom:** Tamamlanmış motor kaynakları bulunmadığından entegre edilmediler.
- **Death Saves 2014 paneli:** `death2014/html-integration.js` kaynağı hem kanonik S-02 arayüzüne hem V5 test kopyasına gömüldü; GM etkinleştirme/hasar/iyileştirme/denge/Tıp ve oyuncu durum görünümü aynı uygulamada. CI panelin gerçek HTML içinde bulunduğunu doğrular. **Tam V5 entegrasyonu hâlâ açık:** eski HP yazma yollarının tümü henüz yönlendirilmedi ve V5 Combat Owner tur ilerletmediği için otomatik death-save tur tetikleyicisi yeni V5 encounter turuna bağlanmış değil. Death Saves migration kaynağı `supabase/migrations/20261226180000_death_saves_2014.sql` olarak V5 migration ağacına eklendi; CI bunu ayrı, geçici V4+S-02 PostgreSQL fixture'ında uygular ve death-save SQL/concurrency kabul testlerini çalıştırır. Canlı migration uygulanmadı.

## 8. Sonraki kabul kapıları

1. Gemini secret'ın Supabase Edge Function runtime'ında doğrulanması ve gerçek Narrative Bridge turunun GM yanıtını kaydedip arayüzde göstermesi.
2. İki oyuncu + GM ile S-02 chat receipt, aynı mesaj retry, sahne görüntüleme ve GM sahne kaydetme tarayıcı kabul testi.
3. Encounter açma ve GM onaylı NPC + çok oyunculu initiative akışını gerçek tarayıcıdan denemek.
4. Combat saldırı/hasar/HP/koşul, Map hareketi/mesafe ve Spell Owner modüllerini tamamlayıp CI ve tarayıcı kabulüne eklemek.
5. Büyü, savaş, sahne ve anlatının ortak V5 Runtime revision/receipt sözleşmesini tamamlamak.

Ana dal henüz birleştirilmedi. Geliştirme ve test tek V5 entegrasyon dalında sürüyor.
