# GM Masası V5 — Otomatik Test Kapanışı ve Oyuncu Test Devri

**Tarih:** 2026-12-26  
**Dal:** `feature/v5-full-integration-20261226`  
**Kod tabanı için son ilgili commit:** `6a3066af03244adb8f5c41e3eb3a65521659c4ef`  
**Kayıt güncellemesi öncesi dal HEAD:** `ce619e6134cb97e41d6206056c26e67b7a92b797`

## Sonuç

Mevcut otomatik doğrulamalar kapatıldı. Geçen testler oyuncu arayüzünü ve bazı altyapı parçalarını doğrular; tam savaş/büyü sisteminin canlı oyuncu oyununda tamamlandığı anlamına gelmez. Canlı oyun verisine test yazımı yapılmadı. Ölüm Kurtarmaları migration'ı canlıya uygulanmadı.

## Geçen otomatik test paketleri

| Paket | Sonuç | Kanıt |
|---|---|---|
| V5 CORE-01A, PostgreSQL 17 ve V4/S-02 kabulü | **Başarılı**; UI sözleşmeleri, sahne/harita, Runtime→Combat Owner imzalı köprü, NPC profili/inisiyatif, S-02 çok oyunculu makbuzlar, Death Saves migration/HP koruması/Tıp makbuzu/eşzamanlılık ve V5 encounter kabulü dahil tüm job adımları geçti | [CI #51962828589](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51962828589) |
| A16.16 + Spell Engine V1 birleşik regresyon | **131/131 test geçti** | [CI #51958470314](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51958470314) |
| V5 hikâye/Runtime/NPC/Sahne kabul paketi | **Başarılı**; Runtime imza/yetki, anlatı köprüsü, GM-only yazma, multiplayer okuma, revizyon çatışması ve retry kontrolleri geçti | [CI #51956195228](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51956195228) |
| S-02 yetenek kontrolü/kurtarma atışı | **Başarılı**; oyuncu kimliğine bağlı izin/makbuz, hedef ve yetenek eşleşmesi, tekrar denemede aynı makbuz | [CI #51957854592](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51957854592) |
| GM Savaş Motoru 0 prototipi | **12/12**; ancak bağımsız prototip, üretim Combat Owner değil | [CI #51958201752](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51958201752) |

Death Saves CI'sinde ilk deneme V4'ün zorunlu karakter şemasına uymayan test verisi yüzünden başarısız oldu. Test karakterleri 2014 Fighter/Human/27 puanlık Point Buy şemasına göre düzeltildi. Sonraki #51962828589 çalışması tam başarıyla bitti.

## Canlı Supabase salt-okunur kontrolü

Proje `bfngnzjgozrlpaavlhjk` **ACTIVE_HEALTHY**; PostgreSQL 17.12. Dağıtılmış Edge Function'lar:

- `gm-v5-runtime`: v6, ACTIVE
- `gm-v5-combat-owner`: v2, ACTIVE
- `gm-context`: v3, ACTIVE
- `gm-orchestrator`: v3, ACTIVE

Canlı veritabanında karşılaşma oluşturma/okuma, NPC profili ve inisiyatif commit RPC'leri ile S-02 zar RPC'leri var. Salt-okunur katalog kontrolünde `gm_death2014` şeması ve Death Saves RPC'leri yoktu. Saldırı/hasar eylemi veya Spell Owner atomik commit RPC yüzeyi de bulunmadı.

## Oyuncuların şimdi deneyebileceği kapsam

Yeni bir test odasında oda oluşturma/katılma, karakter kaydı, oyuncu sohbeti, otomatik GM anlatı hattı, Sahne/Mekân ve mevcut karşılaşma/inisiyatif akışını kontrollü deneyebilirsiniz. S-02'nin desteklediği GM işaretli yetenek kontrolü/kurtarma zarları, ilgili UI işareti ve makbuzu üzerinden denenebilir.

## Oyuncu testi başlamadan önce tamamlanmış sayılmayanlar

1. Tam saldırı/hasar/iyileştirme/koşul/aksiyon ekonomisi/tepki/tur çözümü Combat Owner tarafından yetkili ve atomik olarak yürütülmüyor.
2. Spell Engine V1 yalnızca plan/çözümleme modüllerine ve testlere sahip; Spell Owner, Runtime yönlendirmesi ve karakter kaynaklarını savaş olaylarıyla birlikte commit eden atomik işlem yok.
3. Death Saves paneli iki HTML arayüzüne eklenmiş ve izole PostgreSQL kabulünden geçmiş olsa da migration canlıya uygulanmadı; eski HP yazma yolları ve V5 tur otoritesiyle tam entegrasyon tamamlanmadı.
4. Gerçek tarayıcı otomasyonu, ayrı kullanıcı hesaplarıyla canlı çok oyunculu kabul ve gerçek Gemini sağlayıcı çağrısı burada çalıştırılmadı.

Bu yüzden oyuncu testi **mevcut canlı özelliklerin sınırlı kabulü** olarak yapılmalı; tam mekanik D&D karşılaşması ve büyü kullanımı beklenmemeli. Yeni test odası kullanın; mevcut Raziel kampanyasına test verisi yazmayın.

## Tekrar test kuralı

Yukarıdaki CI çalışmaları bu dalın otomatik test taban çizgisidir. Yalnızca yeni kod/kontrat değişikliği, başarısız CI, hata/regresyon veya açık yeni test talebi olduğunda etkilenen testler tekrar çalıştırılmalıdır. Yalnızca yeni sohbet açılması veya durum sormak testleri baştan çalıştırma gerekçesi değildir.

Kaynak dalı `main` ile birleştirilmiş değildir.
