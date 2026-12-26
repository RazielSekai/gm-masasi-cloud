# GM Masası V5 — Mekanik Motorlar Test Durumu ve Kapanış Kaydı

**Kayıt tarihi:** 2026-12-26  
**Dal:** `feature/v5-full-integration-20261226`  
**Önceki kapsam kaydı:** `7813f0347c6f0f4ffb20edc4ee99ed3ce1ba7b56`  
**Bu güncellemenin commit'i:** `6a3066af03244adb8f5c41e3eb3a65521659c4ef`  
**Durum:** Otomatik test kanıtı olan kapsamlar kaydedildi; mekanik ürün entegrasyonunun tamamı kapanmış değildir.

Bu belge “tüm mekanik motorlar tamamlandı” demek değildir. Geçen test paketlerini, bunların gerçekten neyi kanıtladığını ve henüz entegre edilmemiş işleri birbirinden ayırır.

## 1. Başarılı test kanıtları

### A16.16 ortak savaşçı / hasar çekirdeği

- **103/103 temel test geçti** — Main CI #51762468123; mevcut V5 dalındaki A16.16 çekirdek paketi ve bu temel test dosyaları aynı içerikte korunmuştur.
- **131/131 birleşik paket testi geçti** — Spell Engine V1 testleri de eklenmiş güncel paket, `npm test --prefix GM_MASASI_A16_16_ORTAK_SAVASCI_MOTORU` ile birlikte çalıştırıldı; 0 hata, 0 atlama.
- Kapsam: hedef/oda kimliği, hasar, direnç/bağışıklık/zaafiyet, Geçici Can, iyileştirme, koşullar ve süreler, birleşik olaylar, tekrar/idempotency, revizyon, eşzamanlılık ve A16.15 ile parite vektörleri.
- V5 CI ayrıca Edge içindeki `combatant-engine.v1.js` dosyasının kanonik A16.16 kaynak dosyasıyla birebir eşleştiğini doğruladı.

**Sınır:** A16.16 paketindeki RPC davranışı testlerinin bir bölümü bellek içi referans modeli üzerindedir. Paketin kendi eski savaşçı SQL migration'ı `PROPOSED / NOT DEPLOYABLE` durumundadır; bu pakete ait gerçek Postgres deployment kanıtı değildir. Resmî JSON Schema 2020-12/ajv doğrulaması da atlanmıştır. Bu sınırlar, V5 Combat Owner için ayrıca geçen PostgreSQL kabul testleriyle karıştırılmamalıdır.

Kanıtlar: [Main CI #51762468123](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51762468123) · [Birleşik A16.16 + Spell CI #51958470314](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51958470314)

### V5 Combat Owner, karşılaşma ve inisiyatif

V5 CI #51956195228 ve onu izleyen #51957854592 / #51958201752 çalıştırmalarında aşağıdakiler geçti:

- Runtime → Combat Owner imzalı entegrasyon ve yetki/özellik bayrağı kontrolleri.
- Karakter/NPC savaş profili doğrulaması ve GM onayı.
- Oyuncu inisiyatif makbuzlarının S-02 üzerinden toplanması.
- NPC inisiyatifinin sunucu tarafında üretilmesi ve tekrar denemede aynı makbuzun dönmesi.
- Oyuncu + NPC inisiyatif sonuçlarının tek, atomik karşılaşma sırası kaydında birleştirilmesi.
- PostgreSQL 17 izole kabul testleri: oda kapsamı, makbuzlar, roster, tekrar/idempotency, encounter revision ve atomik commit.

**Sınır:** Bu kanıtlar karşılaşma/roster/inisiyatif sahibini doğrular; tüm saldırı, hasar, eylem ekonomisi, tepki ve durum çözümünün V5 Runtime üzerinden uçtan uca tamamlandığını kanıtlamaz.

Kanıtlar: [V5 CORE-01A CI #51956195228](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51956195228) · [Son mekanik/S-02/prototip CI #51958201752](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51958201752)

### S-02 güvenli zar isteği ve makbuz akışı

- Çok oyunculu inisiyatif kabul testi geçti: iki oyuncunun ayrı kimlikleriyle zar atması, kısmi/eksik sonuçların beklemede kalması, tamamlanan sonuçların okunması, aynı isteğin aynı makbuzu döndürmesi ve eski/bozuk işaretçilerin reddi.
- Yeni PostgreSQL 17 kabul testi normal yetenek kontrolü ve kurtarma atışını da kapsayacak şekilde eklendi ve geçti. İki oyuncuya ayrı Wisdom/Perception ve Constitution kurtarma isteği verilir; oyuncunun diğer oyuncunun işaretçisini tüketmesi, yetenek değiştirmesi, geçersiz yetenek-beceri eşleşmesi ve çok oyunculu odada hedefsiz istek reddedilir; tekrar denemesi yeni zar/mesaj üretmez.
- UI sözleşme testi **18/18 geçti**; oyuncu tarafındaki zar isteğinin işaretçi numarasını koruyarak `s02_roll_gm_request` RPC'sine gittiği doğrulandı.

**Sınır:** Güvenli S-02 kapsamı şu an GM işaretçisine bağlı yetenek/beceri kontrolleri, kurtarma atışları ve inisiyatiftir. Her silah saldırısı, hasar zarı, büyü/eşya zarı için genel amaçlı güvenli zar/izin protokolü tamamlandı demek değildir; eski `dnd_roll_dice` yolu kapalı tutulmaktadır.

Kanıtlar: [S-02 ve V5 kabul CI #51957854592](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51957854592) · [Güncel V5 CI #51958201752](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51958201752)

### Spell Engine V1

- Dört `spell-*.test.js` paketi toplam **28 test** içerir; yeni birleşik A16.16 + Spell paketi **131/131** çalıştırmasında bu testler de birlikte geçti.
- Kanıtlanan alanlar: büyü erişimi, kaynak havuzu/slot planlama, upcast, ritüel, provenance, aksiyon ekonomisi kontrolü, işlem kimliği ve tekrar koruması, makbuz doğrulaması, büyü olaylarının tiplenmesi, saldırı isabeti/kritik ve kurtarma yarım-hasar çözümü.
- Kanıt: [Birleşik A16.16 + Spell CI #51958470314](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51958470314). Önceki odaklı test run'ı: [#51952760314](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51952760314).

**Sınır:** Spell Engine V1 kaynak/slot durumunu kendi başına tüketmez. Kaynak rezervasyonu ile savaş etkilerinin aynı atomik işlemde commit edilmesini sağlayan canlı Spell Owner/Runtime yolu bu testlerin kapsamı değildir. Bu nedenle “büyü motoru tamamen V5'e entegre” olarak işaretlenmemiştir.

### Ölüm Kurtarmaları 2014

Main CI #51762468123 içinde:
- `death2014/bridge.test.cjs` adaptör testleri **4/4 geçti**.
- İzole PostgreSQL 17 üzerinde ölüm kurtarması geçişleri, kısıtlar, GM/oyuncu yetkisi, iyileştirme/dengeye gelme, ilaç kontrolü ve aynı tur için tek zar davranışı kabul testinden geçti.
- Sekiz eşzamanlı istekten tek ölüm kurtarması üretilmesi concurrency testi geçti.

**Arayüz entegrasyonu (26 Aralık):** `death2014/html-integration.js` hem kanonik S-02 HTML'sine hem V5 test kopyasına gömüldü. CI, tam kaynak bloğunun her iki arayüzde birebir bulunduğunu ve JavaScript sözdizimini doğrular. GM etkinleştirme/hasar/iyileştirme/denge/Tıp paneli ile oyuncunun durum görüntülemesi aynı uygulamaya bağlandı.

**Güncel V5 PostgreSQL 17 kabulü:** CI [#51962828589](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51962828589) başarılıdır. Bu çalışmada gerçek V4+S-02 test fikstürü üzerinde migration uygulandı; ölüm geçişleri ve HP yazma koruması kabul edildi; S-02 Tıp makbuzu tüketimi ve sekiz eşzamanlı istekten aynı tur için tek ölüm zarı üretimi geçti. İlk denemede test oyuncusu V4'ün zorunlu karakter şemasını karşılamadığı için hata alındı; test fikstürleri geçerli Fighter/Human/27 puanlık Point Buy karakterlerine dönüştürüldü. Son CI bu düzeltmelerle geçti.

**Sınır:** Eski HP yazma yollarının tümü henüz ölüm olaylarına yönlendirilmedi. V5 Combat Owner henüz yetkili tur ilerletme eylemi üretmediğinden otomatik ölüm kurtarması tetikleyicisi yeni V5 encounter turuna bağlı değil. Migration `supabase/migrations/20261226180000_death_saves_2014.sql` olarak dalda durur. Canlı Supabase migration uygulanmadı; V5 gerçek tarayıcı/çok oyunculu kabulü bekliyor.

Kanıtlar: [V5 Death Saves PostgreSQL 17 kabulü #51962828589](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51962828589) · [Önceki main adaptör/DB testi #51762468123](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51762468123)

### GM Savaş Motoru 0 prototipi

Ayrı prototipin `combat.test.js` dosyasındaki **12/12 test geçti**. Yetki ve kimlik taklidi reddi, geçersiz zar/eylem reddi, kritik/direnç/Geçici Can, sıfır Can ve ölüm kurtarmaları, konsantrasyon kuyruğu, koşullar/hareket, savaş bitişi ve 200 tohumlu tekrarlanabilir çok turlu simülasyon test edildi.

Kanıt: [V5 CI #51958201752](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51958201752)

**Sınır:** `GM_SAVAS_MOTORU_0` mevcut V5 Runtime/Combat Owner üretim yoluna bağlanmış değildir; gerçek oda oturumu, kalıcı DB durumu ve UI entegrasyonu yoktur. Testi geçen bağımsız prototip olarak kalır; aktif V5 savaş motoru olarak sayılmaz.

## 2. Henüz kapanmayan mekanik işler

1. **V5 tam savaş eylem hattı:** Saldırı/hasar/iyileştirme/koşul ve aksiyon ekonomisinin Combat Owner üzerinden yetkili, atomik ve kalıcı oyun akışı.
2. **Genel zar protokolü:** S-02 kontrol/kurtarma/inisiyatif kapsamından saldırı, hasar, büyü ve eşya zarlarına güvenli genişleme.
3. **Spell Owner atomik commit:** Büyü slotu/kaynak tüketimi, konsantrasyon, aksiyon bütçesi, hedef/etki olayları ve makbuzun tek işlemde bağlanması.
4. **Death Saves V5 entegrasyonu:** Eski HP yazma yollarının tamamının ölüm/denge/iyileştirme protokolüne yönlendirilmesi ve V5 oda arayüzünde gerçek kabul.
5. **Savaş Motoru 0:** Prototip üretim yoluna bağlanmayacaksa prototip olarak bırakılmalı; bağlanacaksa ayrıca Runtime, kalıcı durum, yetkilendirme ve UI kabul tasarımı gerekir.
6. **A16.16 eski SQL/şema doğrulaması:** PROPOSED migration için gerçek DB sözleşmesi ve resmi JSON Schema 2020-12 doğrulaması hâlâ ayrı blokajdır. V5 Combat Owner'ın kendi migration/acceptance testlerinin geçmesi, eski A16.16 migration taslağını deployable yapmaz.

Bu maddeler çözülmüş gibi gösterilmeyecektir. Yeni kod ve kabul kanıtı geldikçe bu listenin yalnızca ilgili maddesi güncellenecektir.

## 3. Testleri tekrar çalıştırmama kuralı

Bu belge ve aşağıdaki başarılı CI run'ları, mekanik test kapsamının mevcut doğrulanmış taban çizgisidir:

| Kapsam | Başarılı CI |
|---|---|
| A16.16 + Spell Engine birleşik paket, 131/131 | [#51958470314](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51958470314) |
| S-02 hedefli kontrol/kurtarma + V5 UI sözleşmesi | [#51957854592](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51957854592) |
| GM Savaş Motoru 0 prototipi, 12/12 | [#51958201752](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51958201752) |
| V5 Combat Owner/karşılaşma/inisiyatif | [#51956195228](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51956195228) |
| Death Saves 2014 adaptör/ana paket | [#51762468123](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51762468123) |
| Death Saves V5 migration, HP koruması, S-02 Tıp makbuzu ve concurrency kabulü | [#51962828589](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51962828589) |

**Yeni konuşma açılması, bağlamın sıfırlanması veya yalnızca mevcut durumu sorman aynı testleri yeniden çalıştırma gerekçesi değildir.** Sonraki konuşmada önce bu belgeyi ve mevcut branch/commit'i oku. İlgili motorun kaynak kodu/kontratı değişmediyse, yeni başarısız CI veya hata/regresyon raporu yoksa ve kullanıcı açıkça tekrar istemediyse bu testleri yeniden çalıştırma. Değişiklik olursa yalnızca etkilenen motor ve bağımlı regresyonları çalıştır; tüm paketi gereksiz yere baştan koşturma.

Bu kayıt feature branch içindir; `main` dalına merge edildiği anlamına gelmez. Burada anlatılan CI kabul testleri izole GitHub/PostgreSQL ortamında çalışmıştır; canlı oyun odasına test yazımı veya gerçek oyuncu kabulü yapılmamıştır.
