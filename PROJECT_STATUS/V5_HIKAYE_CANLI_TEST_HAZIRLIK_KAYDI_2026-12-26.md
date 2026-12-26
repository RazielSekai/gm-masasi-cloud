# GM Masası V5 — Tam Entegrasyon ve Canlı Doğrulama Durumu

**Tarih:** 26 Aralık 2026  
**Entegrasyon dalı:** `feature/v5-full-integration-20261226`  
**Ana Supabase projesi:** `bfngnzjgozrlpaavlhjk`

## 1. Kapsam

V5 entegrasyon dalı, yalnızca hikâye testi değildir. Aşağıdaki doğrulanmış modüller aynı V5 dalında birleştirilmiştir:

- NE V2 atomik hikâye/sahne projeksiyonu ve güvenli V4 makbuz tekrar okuması.
- Hikâye Motoru NE V2, Sahne Anlatıcısı/Anlatı Yönetmeni V1 ve NPC Personality V1.
- GM Context, Gemini Orchestrator, imzalı V5 Runtime Narrative Bridge.
- S-02 kimliği, oyuncu sohbeti, istek kimliği ve yinelenmeyen sohbet makbuzu.
- V5 Core 01A karşılaşma kapsamı, Combat Owner, aktif karşılaşma okuması.
- A16.16 Ortak Savaşçı Motoru doğrulayıcısı; GM onaylı NPC savaş profilleri.
- S-02 oyuncu/NPC inisiyatif makbuzları ve atomik karma sıra kaydı.
- A16.35.1 Türkçe arayüz; V5 karşılaşma/inisiyatif paneli aynı test kopyasına geri eklendi.

**Sınır:** V5 Combat Owner şu an karşılaşma ve inisiyatif bütünlüğünü yönetir. Bu, tam saldırı/hasar/HP/hareket/koşul çözüm motorunun tamamlandığı anlamına gelmez. Bu mekanikler ayrıca bağlanmalı ve kabul testlerinden geçmelidir.

## 2. GitHub ve test kanıtı

- Ana dalın dondurulmuş baseline'ı korunuyor: `af221315ac5b46b9033eeb142b75cf189801c6f8`.
- Yeni bütünleşik dal: `feature/v5-full-integration-20261226`.
- CORE-01A ve anlatı entegrasyon CI koşusu #51945052111: **başarılı**. Runtime signer/owner doğrulaması, A16.16 engine kopya eşitliği, NPC inisiyatif, S-02 makbuzları, PostgreSQL 17 kabul, concurrency ve V4 regresyon adımları geçti.
- Son değişikliklerle varsayılan V5 etkinleştirme ve CDN CORS davranışı için yeni CI koşuları ayrıca çalıştırılıyor; sonuçları PASS olmadan bu revizyon tamamlanmış sayılmaz.
- Önceki V5 anlatı CI #51939340857 de 49/49 adım ve hikâye test grubu 87/87 başarıyla geçmişti.

## 3. Ana Supabase'e uygulanan migration grupları

### Anlatı/S-02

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

### Runtime imza anahtarı

- `v5_runtime_signing_key_vault`: Runtime private JWK’yi Supabase Vault içinde şifreli saklayan ve yalnızca `service_role` için okuma RPC’si sunan migration.

## 4. İmza anahtarı güvenliği

- Ed25519 anahtar çifti üretildi.
- Private JWK: Supabase Vault adı `gm_v5_runtime_private_jwk`; Git'e, HTML'e veya kullanıcıya dönük yanıta konulmadı.
- Public key: `gm_combat.trusted_runtime_keys` içinde `gm-v5-runtime-ed25519-20261226`, durum `active`.
- `gm_v5_read_runtime_private_jwk_v1()` yalnızca `service_role` için çalıştırılabilir; `authenticated` rolünde EXECUTE izni yok.
- Runtime kaynak kodu, özel ortam değişkeni yoksa private JWK’yi bu dar RPC üzerinden Vault’tan okur. Bu kod değişikliğinin Edge Function dağıtımına alınması gerekir.

## 5. Edge Functions

Ana Supabase projesinde dört fonksiyon aktif olarak oluşturulmuş durumda:

- `gm-v5-runtime`
- `gm-context`
- `gm-orchestrator`
- `gm-v5-combat-owner`

Yeni Vault key fallback'i ve açık kill-switch varsayılanlarıyla güncel kaynak kodlarının yeniden dağıtılması, yeni CI sonucunun ardından yapılacak.

## 6. Arayüz ve test erişimi

Test arayüzü: `docs/s02/GM_Masasi_A16_35_1_V5_Test.html`

Bu bütünleşik kopyada S-02 sohbeti ve `v5-encounter.js` karşılaşma/inisiyatif paneli birlikte bulunur. Dosya yalnızca Supabase publishable anahtarını taşır; private key, service-role veya Gemini sırrı içermez.

GitHub Pages etkinleştirmesi GitHub App yetki kısıtı nedeniyle başarısız oldu. Yayın adayı jsDelivr CDN üzerinden sunulacak; adresin dış erişimi doğrulanmadan “yayında” denmeyecek.

## 7. Bloke / henüz bütünleşmemiş motorlar

- **Gemini gerçek çağrısı:** Orchestrator `GEMINI_API_KEY` olmadan yanıt üretemez. Ana Supabase Edge Function Secrets/Vault içinde bu anahtarın bulunduğuna ilişkin doğrulanmış kanıt yok. Anahtar tarayıcıya veya GitHub'a konulmamalıdır.
- **Sahne/Mekân Motoru:** `gm_scene` deterministik kaynak ve testleri var; V5 Runtime, kalıcı sahne revizyonu, S-02 yetkisi ve çok oyunculu arayüze tam entegrasyonu henüz yapılmadı.
- **Büyü Motoru:** Kanonik 2014 büyü kataloğu/araştırma verileri mevcut; V5 Spell Engine/Owner kaynakları bu entegrasyon dalında yok. Büyü çözümü tamamlanmış sayılmaz.
- **Tam Savaş Mekanikleri:** Karşılaşma/initiative katmanı var; saldırı, hasar, HP, hareket, koşul, konsantrasyon ve ölüm kurtarmaları için tam V5 Owner akışı ayrıca bağlanmalı.
- Lore Weaver, LoreMap ve Loom için mevcut tamamlanmış motor kaynağı yok; aktarılmış gibi gösterilmeyecek.

## 8. Kabul testi kapısı

V5 şu aşamada **kaynak/şema/CI entegrasyonu doğrulanmış**, fakat **gerçek Gemini ve tarayıcı üzerinden çok oyunculu uçtan uca kabul testi bekliyor**.

Canlı kabul için sıralı test: gerçek oyuncu JWT'si → S-02 chat makbuzu → Runtime imzası → GM Context → Orchestrator/Gemini → NE V2/V4 atomik kayıt → ekranın yeni GM mesajını göstermesi → yeniden yükleme/tekrar deneme. İnisiyatif kabulü ayrıca en az iki oyuncu ve bir GM onaylı NPC ile yapılmalı.

Ana dal henüz birleştirilmedi. Bu çalışma bütünleşik V5 dalında tutuluyor.
