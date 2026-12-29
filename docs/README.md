# GM Masası — Tek Resmî Test Arayüzü


> **Test ve oyuncu kabulü için tek geçerli arayüz:** [GM Masası A16.35.1 · S-02 canlı arayüzünü aç](https://cdn.jsdelivr.net/gh/RazielSekai/gm-masasi-cloud@a8a51f8d11993d8830b39e2d5600840b510e21cf/s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html)
>
> Eski V5 test HTML'si artık ayrı bir arayüz olarak kullanılmaz; eski adresi aynı güncel arayüze yönlendirilir. Tarihî HTML dosyaları kaynak/karşılaştırma amacıyla depoda kalabilir, ancak test başlangıç noktası değildir.

## Canlı oyuncu arayüzü

[GM Masası A16.35.1 · S-02 canlı arayüzünü aç](https://cdn.jsdelivr.net/gh/RazielSekai/gm-masasi-cloud@a8a51f8d11993d8830b39e2d5600840b510e21cf/s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html)

### Harita Motoru v1.4.0

Harita editörü 15 ayrı mekân ailesini destekler: Orman, Mağara, Han, Zindan, Köy/Kasaba, Şehir Mahallesi, Pazar/Çarşı, Tapınak, Demirci Atölyesi, Mezarlık, Liman/Rıhtım, Kale/Hisar, Maden/Ocak, Kanalizasyon ve Büyücü Kulesi. Her aile ayrı geometri üreticisi ve SVG çizicisi kullanır. Eski gömülü SVG nesneleri korunurken asset örnekleri sürümlü `assetId`/`assetVersion`, hücre footprint'i, anchor, dönüş, varyant ve durum bilgileriyle saklanır. 1×1, 2×1 ve 2×2 yerleşim; fiziksel nesne çarpışması; dekoratif örtüşme; masa/raf gibi destek yüzeylerine eşya bağlama desteklenir. S-02 sahne kaydı 15 türün tamamını kabul eder ve asset referansını sunucudaki katalogla doğrular.

Harita ailelerinin araştırma ve genişleme planı: [15 mekân ve sonraki macera ortamları yol haritası](gm_scene/SCENE_FAMILY_ROADMAP_2026-12-29.md).

Harici görsel asset kataloğu şimdilik boştur; bu sürüm kaynak obje dosyalarını üretime yüklemez. Aktarım hattı ise hazırdır: kaynak ZIP/paket manifesti ve PNG/SVG SHA-256 doğrulaması, motor alanlarına dönüştürme, özgün metadata'yı koruma ve sürümlü Storage yayımlama aracı eklendi. Obje paketi onaylandığında önce kuru doğrulama, ardından açıkça istenirse yayımlama yapılır. Ayrıntılar: [Nesne Kütüphanesi Aktarım Hattı](../gm_scene/OBJECT_LIBRARY_INGEST_V1.md).

Bu bağlantı, `main` dalında doğrulanan bağımsız HTML dosyasının sabit commit'e bağlı CDN kopyasını sunar. Tarayıcıdaki varsayılan Supabase bağlantı ayarı üretim projesine aittir ve yalnızca publishable anahtar kullanır; service-role anahtarı içermez. Karakter ilerleme kayıtları JWT doğrulamalı `gm-character-save` Edge Function'a gider.

Kaynak HTML: [GitHub'da görüntüle](https://github.com/RazielSekai/gm-masasi-cloud/blob/a8a51f8d11993d8830b39e2d5600840b510e21cf/s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html)


A16.35.1 ana arayüzünde şu modüller aynı oda deneyiminde yer alır: S-02 oyuncu sohbeti, V5 imzalı anlatı hattı, karşılaşma/inisiyatif paneli ve S-02 kalıcı kayıtlı Sahne/Mekân sekmesi.

Oyuncu serbest sohbeti `narrative.turn`, tüm oyuncuların hamlelerinden sonra çalışan otomatik GM turu ise `narrative.gm_turn` komutuyla V5 Runtime üzerinden yönlendirilir. GM turunda oda/GM anahtarı sunucu tarafında doğrulanır; mevcut GM Context, NPC Personality, Anlatı Yönetmeni ve GM_UPDATE_V4/NE V2 kayıt hattı korunur.

**[GM Masası V5 otomatik hikâye test kapanış kaydını görüntüle](V5_STORY_TEST_CLOSEOUT_2026-12-26.md)**

Otomatik hikâye entegrasyon/regresyon kapsamı 2026-12-26 tarihinde CI #51956195228 ile kapatıldı. Yeni konuşma açılması tek başına bu testleri yeniden çalıştırma gerekçesi değildir; kapsam ve tekrar koşulları kapanış kaydında yazılıdır. Gerçek Gemini sağlayıcı çağrısı ve gerçek oyunculu/tarayıcı kabulü ayrıca beklemededir.

**[GM Masası V5 mekanik motorları test durumunu ve tekrar çalıştırmama kaydını görüntüle](V5_MECHANICS_TEST_STATUS_2026-12-26.md)**

**[GM Masası V5 otomatik test kapanışını ve oyuncu test kapsamını görüntüle](V5_AUTOMATED_TEST_HANDOFF_2026-12-26.md)**

**[GM Masası V5 motor tamamlama teknik denetimini görüntüle](V5_ENGINE_COMPLETION_AUDIT_2026-12-26.md)**

V5 PC/NPC savaş durumu ilk Owner dilimi, GM karşılaşma paneli ve atomik hasar/iyileştirme/koşul işlemleri 2026-12-26 tarihinde PostgreSQL 17 kabulünden geçti: [CI #51968241089](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51968241089). Bu dilimin sınırları ve saldırı/büyü/tur ekonomisi eksikleri teknik denetimde ayrıştırılmıştır.

S-02 GM işaretli silah saldırısı/hasar zar makbuzu ve oyuncu saldırı kartı da PostgreSQL 17 + UI/Runtime kabulinden geçti: [CI #51970293106](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51970293106). Makbuz hasarı henüz Combat Owner üzerinden HP'ye uygulamaz; bu sınır teknik denetimde kayıtlıdır.

S-02 saldırı makbuzunun oyuncu JWT'siyle V5 Runtime → Combat Owner zincirinden geçip HP'ye tam bir kez uygulanması, retry ve ikinci tüketim reddiyle birlikte PostgreSQL 17 kabulinden geçti: [CI #51972601173 — 64/64](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51972601173). Ayrıntılar teknik denetimin 12. bölümünde.

V5 temel Attack Action bütçesi ve GM kontrollü tur devri de imzalı Runtime → Combat Owner hattı, aynı turda ikinci saldırının reddi, yeni tur haklarının resetlenmesi ve idempotent sıra devriyle PostgreSQL 17 kabulinden geçti: [CI #51975276932 — 64/64](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51975276932). Ayrıntılar teknik denetimin 13. bölümünde. Extra Attack, bonus action/off-hand, reaction, movement ve Spell Owner entegrasyonu hâlâ açık; canlıya deploy edilmedi.

**[V5 özel Runtime/Combat RLS sertleştirme migration'ı](../supabase/migrations/20261226190000_v5_private_owner_rls_hardening.sql)** — CI kabulinden sonra canlıya ayrıca planlanacaktır.

Mekanik test kanıtları 2026-12-26 tarihinde A16.16/Spell Engine birleşik CI #51958470314, S-02 kabul CI #51957854592, GM savaş prototipi CI #51958201752 ve Death Saves PostgreSQL 17 kabulü CI #51962828589 ile kaydedildi. Test kapsamlarının geçmesi tüm mekanik motorların V5'e entegre edildiği anlamına gelmez; açık entegrasyon işleri ve tekrar koşulları mekanik durum belgesindedir.

Canlı Supabase ile ana dal arasındaki son dağıtım farkları, eksik migration/Edge Function listesi ve güvenli release sırası için: [V5 Production Playability Gate](V5_PRODUCTION_PLAYABILITY_GATE_2026-12-26.md).

Canlı test kaynağı: `main` dalındaki `s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html`

Canlı Supabase projesine bağlanır. HTML yalnızca publishable key içerir; private signer, service-role veya Gemini secret içermez.

GitHub CI #51948469181 ve PostgreSQL 17 sahne kabul testi #51947583874 geçti. Gerçek Gemini turu için `GEMINI_API_KEY` Supabase Edge Function Secrets içinde mevcut olmalı; bu secret'ın mevcut olup olmadığı bu bağlantıdan doğrulanamıyor. Gerçek çok oyunculu tarayıcı kabulü henüz yapılmadı.
