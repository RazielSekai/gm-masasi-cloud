# GM Masası V5 — Canlı Hikâye Testi Hazırlık Kaydı

**Tarih:** 2026-12-26  
**Kapsam:** V5 anlatı/oyuncu akışı; geliştirme aşamasındaki Savaş/Spell/Dünya/Lore Weaver/LoreMap/Loom motorları bu testten hariçtir.

## 1. Kaynak ve dağıtım sınırı

- GitHub deposu: `RazielSekai/gm-masasi-cloud`
- Test yayını dalı: `release/v5-story-test-20261226`
- Kod kaynağı: `feature/v5-narrative-bridge-20261226` (başarılı CI #51939340857; 49/49 CI adımı, hikâye test grubu 87/87)
- Ana dalın dondurulmuş baseline'ı değiştirilmedi: `af221315ac5b46b9033eeb142b75cf189801c6f8`
- GitHub Pages otomatik etkinleştirme denemesi GitHub Actions App token'ının Pages site oluşturma izni olmadığı için başarısız oldu; Pages iş akışı kaldırıldı. Bunun yerine açık depodaki dosya jsDelivr üzerinden sunulur. Sabit dal: `v5-story-test`. Test adresi: `https://cdn.jsdelivr.net/gh/RazielSekai/gm-masasi-cloud@v5-story-test/docs/s02/GM_Masasi_A16_35_1_V5_Test.html`. Hikâye test HTML'i A16.35.1'dir; yalnızca `v5-encounter.js` yükleyicisi çıkarılmıştır. Diğer ana arayüz ve S-02 sohbet kodu korunur.

## 2. Ana Supabase üzerinde uygulanan migration'lar

Proje: `bfngnzjgozrlpaavlhjk`

| Supabase migration kaydı | Amaç |
|---|---|
| `v5_narrative_runtime_key_registry` | Yalnızca imza anahtarı kayıt tablosu ve özel `gm_combat` şeması |
| `v5_narrative_runtime_key_rpc_bridge` | Yalnızca imza anahtarı kayıt/okuma RPC köprüsü |
| `ne_v2_atomic_scene_projection_v1` | NE V2 atomik hikâye yazımı ve sahne/NPC projeksiyonu |
| `gm_v4_receipt_safe_readback_v1` | Önceki V4/NE işleminin güvenli makbuz okuması |
| `s02_v5_narrative_runtime_bridge` | S-02 üyelik ve sunucu kimliği doğrulaması; servis rolü izinleri |
| `s02_chat_request_idempotency_v1` | Oyuncu sohbetinde aynı request kimliğiyle yinelenmeyen yazım |

Bu canlı hazırlıkta `gm_runtime` işlem tabloları, `gm_combat.encounters`, karşılaşma/inisiyatif tabloları veya Combat Owner kurulmadı. `gm_combat.encounters` yokluğu canlı sorguyla doğrulandı. Var olan oda, karakter, mesaj, envanter ve V4 verileri silinmedi veya sıfırlanmadı.

## 3. Dağıtılmış Edge Functions

Ana Supabase projesine JWT doğrulaması açık olarak dağıtıldı:

- `gm-v5-runtime` — v1
- `gm-context` — v1
- `gm-orchestrator` — v1

`gm-v5-combat-owner` dağıtılmadı.

## 4. Henüz tamamlanmamış çalışma koşulları

Edge Function'ların gerçek anlatı turunu çalıştırması için Supabase Dashboard > Edge Functions > Secrets bölümünde aşağıdaki değerler tanımlanmalıdır:

- `GEMINI_API_KEY` — mevcut Gemini sağlayıcı anahtarı.
- `GM_V5_CORE_01A_ENABLED=true`
- `GM_V5_NARRATIVE_BRIDGE_ENABLED=true`
- `GM_V4_WRITE_ENABLED=true`
- `GM_V5_RUNTIME_ALLOWED_ORIGINS=https://razielsekai.github.io`
- `GM_V5_ATTESTATION_ALGORITHM=EdDSA`
- `GM_V5_RUNTIME_SIGNING_KEY_ID` ve `GM_V5_RUNTIME_PRIVATE_JWK` — Runtime imza anahtarı.

Supabase'in yerleşik `SUPABASE_URL`, `SUPABASE_ANON_KEY` ve `SUPABASE_SERVICE_ROLE_KEY` ortam değişkenleri fonksiyon çalışma ortamında otomatik bulunmalıdır. Bu secret değerleri GitHub'a, HTML'e veya sohbet metnine yazılmamalıdır.

Bu değerler tanımlanmadan test arayüzü açılabilir fakat V5 anlatı Runtime güvenlik bayrakları kapalı olduğundan canlı Gemini anlatı turu tamamlanmış sayılmaz.

## 5. Kabul kapsamı

İlk gerçek oyuncu denemesinde yalnızca şunlar kabul edilecek: oda oluşturma/katılma, S-02 kimlik ve çok oyunculu sohbet, aynı işlem kimliği/makbuz, V5 Runtime → GM Context → Orchestrator → Gemini → V4/NE atomik hikâye yazımı, yeniden yükleme/tekrar deneme.

Savaş eylemleri, inisiyatif, büyü çözümü ve geliştirilmekte olan dünya/harita motorları test kapsamı dışındadır.

## 6. Yayın erişimi

- GitHub Pages gerekli repository ayarına bu bağlantıdan izin veremedi; bu nedenle Pages URL'si henüz yoktur.
- jsDelivr bağlantısı doğrudan HTML dosyasını tarayıcıda sunmak için kullanılır. Depo public olduğundan docs altındaki dosyalar herkese açıktır; hiçbir secret bu klasöre konulmaz.

## 7. Geri dönüş yaklaşımı

- GitHub Pages yayını yalnızca `release/v5-story-test-20261226` dalını kullanır; ana dal değişmez.
- Edge Function kodu yalnızca üç hikâye/bağlam fonksiyonuyla sınırlıdır.
- V5 anlatı bayrakları kapatılarak yeni sohbet köprüsü durdurulabilir; V4 mevcut tabloları ve geçmiş kayıtlar korunur.
- Yeni migration'lar eklemelidir; mevcut oyun verisi üzerinde silme/sıfırlama yapılmamıştır.
