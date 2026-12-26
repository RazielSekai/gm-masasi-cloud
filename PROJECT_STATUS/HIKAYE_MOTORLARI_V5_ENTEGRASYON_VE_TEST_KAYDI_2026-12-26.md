# GM Masası — Hikâye Motorları V5 Entegrasyon ve Test Kaydı

**Kayıt tarihi:** 2026-12-26  
**Kapsam:** Yalnızca Hikâye Motoru NE V2, Sahne Anlatıcısı / Anlatı Yönetmeni V1 ve NPC Kişilik Motoru V1.  
**Durum:** Üç motorun kod entegrasyonları mevcut feature dalında yapılmış ve otomatik testleri başarılıdır. Canlı oyuncu / dağıtılmış sağlayıcı kabulü ayrı ve hâlâ bekleyen doğrulamadır.

> **Gelecek ChatGPT oturumları için kalıcı not:** Bu belgeyi önce oku. Aşağıda listelenen hikâye motorlarının entegrasyonunu ve otomatik testlerini yeniden tartışmaya veya aynı testleri sebepsiz yere tekrar koşturmaya gerek yoktur. Kaynak kod veya sözleşmeler değişmedikçe bu kayıt geçerli kabul edilmelidir. Yalnızca açıkça listelenen canlı/staging kabulü beklemektedir.

## 1. Kaynak ve doğrulanmış commit

- Repository: `RazielSekai/gm-masasi-cloud`
- Feature branch: `feature/v5-narrative-bridge-20261226`
- Bu kayıt yazılmadan önce test kapsamı genişletilmiş commit: `30c2a900f106e205e3fc87fb3bd780b9a5916273`
- Aynı commit için başarılı CI: [Run #51939340857](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51939340857)
- Main / donmuş baseline: `af221315ac5b46b9033eeb142b75cf189801c6f8` — bu çalışma sırasında değiştirilmedi.
- Bu feature dalı main'e merge edilmedi. Canlı Supabase'e migration veya Edge Function deploy edilmedi.

## 2. Motorların entegrasyon durumu

| Motor | Entegrasyon noktası | Sonuç |
|---|---|---|
| **Hikâye Motoru NE V2** | Orchestrator'ın `submit_gm_update_v4` çağrısı → V4 adapter normalizasyonu → `dnd_apply_gm_update_v4` atomik NE katmanı | **Entegre; izole PostgreSQL kabul testleri geçti.** |
| **Sahne Anlatıcısı / Anlatı Yönetmeni V1** | `NARRATIVE_DIRECTOR_V1_INSTRUCTION` → `PLAYER_NARRATOR_SYSTEM_INSTRUCTION` → Orchestrator'ın gerçek Gemini Interactions çağrısı | **Entegre; Orchestrator ve sözleşme testleri geçti.** |
| **NPC Kişilik Motoru V1** | `npc-personality.ts` doğrulama/projeksiyon → Orchestrator özel NPC planlayıcısı ve profil üreticisi → aynı V4 yazımında profilin saklanması | **Entegre; handler ve izole PostgreSQL kabul testleri geçti.** |

### 2.1 Hikâye Motoru NE V2

NE V2 ayrı bir anlatıcı modeli değildir; anlatı turunun yapılandırılmış durumunu güvenli ve atomik biçimde saklayan hikâye durumu katmanıdır. Entegrasyon şu işleri kapsar:

- Sahnedeki NPC kimliklerinin doğrulanması ve aktif sahne projeksiyonunun yenilenmesi.
- Anlatı oturumu, ton, gerilim, aktif/çözülmüş hikâye kancaları ve tur metaverisinin kaydı.
- NPC–oyuncu güven/romantizm/kıskançlık değişimlerinin doğrulanması ve uygulanması.
- NPC'nin öğrendiği / habersiz kaldığı fact referanslarının sahne ve kanıt kontrolleriyle saklanması.
- Mekanik V4 makbuzuyla anlatı makbuzunun ayrılması; başarısız NE alt işleminin kısmi anlatı yazımı bırakmaması.
- Aynı işlem tekrarlandığında mevcut makbuzun güvenli biçimde geri okunması.

**Başlıca kanıt:** `tests/gm-update-v4-postgres/npc_personality_acceptance.sql` ve `supabase/migrations/20261226100000_ne_v2_atomic_scene_projection_v1.sql`. Bu kabul testi geçici PostgreSQL 17 CI veritabanında çalışır; canlı veritabanına uygulanmış değildir.

### 2.2 Sahne Anlatıcısı / Anlatı Yönetmeni V1

`supabase/functions/gm-orchestrator/handler.ts` içindeki Anlatı Yönetmeni V1 yönergesi oyuncuya dönük anlatıcı talimatına bağlanmıştır. Testler bu talimatın yalnızca dosyada bulunmasını değil, gerçek Orchestrator Gemini çağrısına verildiğini denetler.

Sözleşme; oyuncu iradesini koruma, doğrulanmamış sonucu kesinleştirmeme, sahne ritmi ve duyusal anlatım, NPC seslerinin ayrıştırılması, gizli GM bilgisinin sızdırılmaması ve mekanik sonuç uydurmama kurallarını içerir.

**Başlıca kanıt:** `supabase/functions/gm-orchestrator/narrative-director-v1.contract.test.mjs`, `supabase/functions/gm-orchestrator/handler.test.mjs` ve `supabase/functions/gm-narrator/handler.test.mjs`.

### 2.3 NPC Kişilik Motoru V1

NPC kişilik profili ve davranış planlaması anlatıcıdan ayrı bir özel bağlam yolunda çalışır:

- `npc-personality.ts` profil şemasını/alanlarını doğrular ve planlayıcıya sınırlı profil projeksiyonu hazırlar.
- Önemli ve adlandırılmış NPC için profil taslağı yalnızca gözlemlenmiş gerçekler ve doğrulanmış repliklerden hazırlanır.
- Özel planlayıcı, GM-özel gündem / bilgi sınırları / ilişki durumunu kullanarak yalnızca izinli, gözlemlenebilir davranış işaretleri üretir.
- Oyuncu anlatıcısına ham kişilik profili veya gizli gündem değil, doğrulanmış davranış yönergesi gönderilir.
- Yeni kişilik profili aynı tek V4 anlatı yazımında saklanır; profil revizyon ve kanıt kuralları doğrulanır.
- Planlayıcı geçersiz çıktı verirse gizli bağlam oyuncuya aktarılmaz; NPC yönlendirmesi fail-closed kalır.

**Başlıca kanıt:** `supabase/functions/_shared/npc-personality.test.mjs`, `supabase/functions/gm-orchestrator/handler.test.mjs` ve PostgreSQL kabul testi `tests/gm-update-v4-postgres/npc_personality_acceptance.sql`.

## 3. Geçmişte tamamlanmış otomatik testler

### 3.1 V5 CI — genişletilmiş hikâye testleriyle son başarılı koşu

[GitHub Actions Run #51939340857](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51939340857)

- Head SHA: `30c2a900f106e205e3fc87fb3bd780b9a5916273`
- Sonuç: **success**
- CI iş adımları: **49/49 başarılı**
- Hikâye / Orchestrator / V4 adapter Node test grubu: **87 test, 87 geçti, 0 başarısız, 0 atlandı.**

Bu koşuda özellikle şu altı test dosyası doğrudan çalıştırıldı:

1. `supabase/functions/_shared/npc-personality.test.mjs`
2. `supabase/functions/gm-context/handler.test.mjs`
3. `supabase/functions/gm-narrator/handler.test.mjs`
4. `supabase/functions/gm-orchestrator/handler.test.mjs`
5. `supabase/functions/gm-orchestrator/narrative-director-v1.contract.test.mjs`
6. `tests/gm-v4-orchestrator/v4-adapter.test.mjs`

Test logu bu komut için `# tests 87 / # pass 87 / # fail 0` sonucunu kaydeder.

### 3.2 NE V2 / NPC kişilik PostgreSQL kabulü

Aynı V5 CI koşusunda şu kontroller de başarılıdır:

- NPC kişilik profili için bağımsız, temiz V4 fixture üzerinde PostgreSQL kabul testi.
- NE V2 migration uygulaması ve anlatı durumu kabul testi.
- Geçersiz NPC bilgi güncellemesinin reddedilmesi; kısmi anlatı yazımı bırakmaması.
- Geçerli tekrar denemesinde mekanik makbuzun yinelenmeden anlatı durumunun uygulanması.
- Sahne NPC projeksiyonu, NPC bilgi referansları, ilişki değişimleri, gerilim ve hikâye kancalarının okunup doğrulanması.
- Güvenli V4/NE makbuzunun tekrar okuması ve yanlış GM anahtarıyla erişimin reddi.

Bu testler **CI'ın geçici PostgreSQL 17 veritabanında** yapılmıştır; canlı Supabase testi değildir.

### 3.3 Gerçek handler zinciri entegrasyon testi

`supabase/functions/_shared/gm-v5-runtime-integration.test.ts` içinde gerçek Runtime handler ve gerçek Orchestrator handler birlikte çağrılır. Test; S-02 kullanıcı oturumundan Runtime üyelik doğrulamasına, imzalı attestation'a, Orchestrator'a, kontrollü Gemini function-call akışına ve V4/NE makbuzuna uzanan tek işlem kimliğini denetler.

Bu testte dış Gemini API'si ve Supabase RPC bağımlılıkları kontrollü fixture/mock kullanır. Dolayısıyla gerçek üretim sağlayıcısı veya canlı Edge Function testi olarak yorumlanmamalıdır.

### 3.4 Önceki başarılı V5 CI

[GitHub Actions Run #51934303458](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51934303458), ikinci denemesinde aynı feature dalı commit'i `eca774d0794b670918b86961074ae01af7d70e05` üzerinde **49/49 adım başarılı** kapandı. Sonraki #519393 koşusu hikâye odaklı test dosyalarını V5 CI komutuna ayrıca ekledi.

## 4. Açık kalan doğrulamalar — yeniden geliştirme değil, son kabul

Aşağıdakiler tamamlanmış motor entegrasyonlarını tekrar tasarlama gerekçesi değildir. Bunlar yalnızca canlı/staging kabul sınırlarıdır:

1. **Gerçek S-02 tarayıcı kabulü:** Mevcut eski Playwright kimlik testi A16.35.0 sayfasını hedefliyordu; yeni A16.35.1 V5 sohbet akışı için gerçek tarayıcı/multiplayer kabulü ayrı yapılmalıdır.
2. **Gerçek staging Supabase Edge Function:** Dağıtılmış Runtime, Orchestrator ve GM Context fonksiyonlarının gerçek Supabase yetki/RPC yapılandırmasıyla çalışması doğrulanmalıdır.
3. **Gerçek Gemini sağlayıcısı:** Gerçek staging API anahtarı ve model çağrısıyla uçtan uca bir anlatı turu doğrulanmalıdır.

Bu üç adım yapılmadan “canlı üretimde kesin doğrulandı” denmemelidir. Ancak bunların beklemesi, üç motorun entegrasyon kodunun ve yukarıdaki otomatik/izole kabul testlerinin yapılmadığı anlamına gelmez.

## 5. Gelecek oturumlar için çalışma kuralı

- İlk olarak bu kayıt ve belirtilen CI koşusu kontrol edilsin.
- NE V2, Anlatı Yönetmeni V1 ve NPC Kişilik V1'in entegrasyon/test çalışmaları tekrar tekrar baştan ele alınmasın.
- Kaynak kod veya arayüz/sözleşme değişmediyse bu otomatik testleri sırf yeniden güvence almak için tekrar çalıştırmak yerine, kalan staging/tarayıcı kabulüne odaklanılsın.
- Bir test yeniden çalıştırılırsa bunun sebebi (kod değişikliği, regresyon şüphesi veya başarısız canlı kabul) açıkça yazılsın.
- Test edilmeyen canlı sağlayıcı ve oyuncu tarayıcısı kapsamı tamamlanmış gibi sunulmasın.
- Kombat ve Spell Engine tasarım/entegrasyon kapsamı bu belgenin dışındadır.

**Sonuç:** 2026-12-26 itibarıyla üç hikâye motorunun V5 anlatı akışındaki entegrasyon kodu mevcuttur. Son genişletilmiş V5 CI başarılıdır (49/49 adım; hikâye odaklı 87/87 Node testi). Bekleyen iş motorları yeniden yapmak değil, gerçek staging ve oyuncu arayüzü kabulünü tamamlamaktır.
