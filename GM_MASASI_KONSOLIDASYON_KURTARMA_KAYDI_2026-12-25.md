# GM Masası — Konsolidasyon ve Kurtarma Başlangıç Kaydı

**Denetim tarihi:** 2026-12-25  
**Kaynak depo:** `RazielSekai/gm-masasi-cloud`  
**Esas alınan Git dalı:** `main`  
**Değişiklik kapsamı:** Yalnızca bu denetim belgesi. Bu kayıt hazırlanırken canlı/test veritabanlarında, Edge Function dağıtımlarında, odalarda veya oyun verilerinde değişiklik yapılmadı.

## 1. Kesin bulgular

### 1.1 GitHub ana dalı ve oyun arayüzü

- Depo erişilebilir; varsayılan dal `main`.
- Ana daldaki mevcut istemci `s02/GM_Masasi_A16_35_0_S02.html` (SHA-256 yerine Git blob SHA: `92135f47329df7139670c2d8bf14fe566e067b3a`).
- Dosya 13.958 satır. Supabase istemcisini ayar ekranında verilen URL/anon anahtarı ile başlatıyor; bu değerler tarayıcı yerel ayarlarında saklanıyor. Dosya kendi içinde belirli bir Supabase proje referansını sabitlemiyor.
- Bu ana dal HTML dosyasında `gm-orchestrator`, `gm-context`, `gm-player-bridge`, `/functions/v1`, `functions.invoke` veya Gemini çağrı kodu bulunmuyor. Mevcut istemci S-02 RPC yönlendirmelerini kullanıyor.
- Dolayısıyla Gemini'nin test ortamında çalışmış olması, GitHub `main` arayüzünün Gemini'ye bağlandığını kanıtlamıyor. Mevcut `main` istemcisinde bu bağlantı yok.

### 1.2 Bağlı Supabase hesabındaki veri taşıyan proje

- Proje ref: `bfngnzjgozrlpaavlhjk`
- Durum: `ACTIVE_HEALTHY`
- Edge Function listesi: boş.
- Migration defterinde dokuz S-01/S-02 kaydı bulunuyor; V4/NPC/Gemini test zinciri bu listede görünmüyor.
- Buna rağmen veritabanında V4 ve anlatı tabloları mevcut. Denetim anındaki örnek satır sayıları: 4 oda, 6 oyuncu, 284 mesaj, 14 Atlas kaydı, 67 Günlük kaydı, 68 GM_UPDATE_V4 makbuzu, 55 GM hafıza arşivi kaydı.
- Bu proje gerçek oyun verisi taşıdığı için korunması gereken veri kaynağı olarak ele alınmalı. Ancak istemci URL'si kullanıcı tarafından girildiğinden, kullanıcının bilgisayarındaki açık HTML'in şu anda bu projeye bağlandığı ayrıca doğrulanmış değildir.

### 1.3 İzole Gemini test projesi

- Proje adı: `gm-masasi-gemini-test`
- Proje ref: `hpwgkkmxegevrtfjqkyc`
- Durum: `ACTIVE_HEALTHY`
- Aktif Edge Function sürümleri:
  - `gm-orchestrator` v10 — JWT doğrulaması açık.
  - `gm-context` v4 — JWT doğrulaması açık.
  - `gm-player-bridge` v4 — platform JWT kontrolü kapalı; fonksiyon içi kod gerçek Supabase kullanıcı JWT'sini, anonim olmayan kullanıcıyı ve test allowlist/oda üyeliğini doğruluyor.
- Bu projede V4 temel şema/yazma, hafıza gölge denetimi, Narrative/Gateway, NPC Personality guard ve Efe test köprüsü için test migration'ları bulunuyor.
- Projede sentetik test odaları ve test kayıtları var. Bu ortam, gerçek oyun verisi taşıyan proje ile aynı değil.
- PR #28'in gerçek tarayıcıdan Efe katılımı ve ilk Gemini oyun turu kabulü hâlâ bekleyen doğrulamadır. Dağıtılmış fonksiyonların ACTIVE olması tek başına tarayıcı uçtan uca testinin geçtiği anlamına gelmez.
- Test köprüsündeki sabit localhost kaynak sınırı ve kullanıcı allowlist'i, genel oyuncu erişimi için yeniden tasarlanmalı; test güvenlik sınırları canlıya aynen kopyalanmamalıdır.

### 1.4 Veri taşıyan proje ile test projesi arasında şema farkı

İki veritabanı salt-okunur tablo/kolon envanteriyle karşılaştırıldı. Ortak çekirdek tabloların önemli bölümü benzer olsa da şemalar birebir aynı değil:

| Fark | Veri taşıyan proje `bfng…` | Test projesi `hpwg…` |
|---|---|---|
| `public.dnd_character_libraries` | Var (2 kayıt) | Yok |
| `gm_s02.roll_requests` | Var | Yok |
| `public.narrative_audit_events` | Yok | Var (0 kayıt) |
| `public.dnd_memory_shadow_runs` | Temel kolon seti | `inventory_batch_id` ve `inventory_events_through_seq` ek kolonları var |

Bu, test şemasının veri taşıyan şemanın basitçe daha ileri bir kopyası olmadığını kanıtlıyor. Her iki yönde de farklı tablolar/kolonlar bulunuyor. Test migration'larını topluca canlıya uygulamak, tabloyu yeniden oluşturmak veya test veritabanını canlı verinin yerine koymak yasaktır. Önce her migration'ın etkisi tablo/kolon/RPC bazında karşılaştırılmalı; yalnızca eksik ve uyumlu parçalar ileriye dönük, eklemeli ve geri dönüş planlı biçimde taşınmalıdır.

Ek olarak veri taşıyan projede V4 tabloları ve makbuz kayıtları bulunmasına rağmen migration defterinde yalnızca S-01/S-02 kayıtlarının görünmesi, veritabanı geçmişinin mevcut şemayla tam eşleşmediğini gösteriyor. Bu nedenle migration defteri, Git migration klasörü ve gerçek veritabanı kataloğu ayrı ayrı uzlaştırılmadan yeni migration zinciri başlatılmamalıdır.

## 2. GitHub değişikliklerinin sınıflandırılması

### Ana dala birleştiği doğrulanan temel

- PR #9 — S-02 oyuncu kimliği ve sunucu otoriteli zar temeli: merged.
- PR #11 — S-02 sunucu taraflı oyuncu görünürlüğü: merged.
- PR #14 — görünürlük katmanının temiz aktarımı: merged.

Birleştirme, canlı Supabase migration/deployment yapıldığı anlamına gelmez. PR açıklamalarında canlı geçiş adımları ayrıca ayrılmıştır.

### Ana dala birleşmemiş, birbirine bağlı Gemini/NPC çalışmaları

- PR #23 — GM Context Gateway + Tool Router V1.
- PR #24 — Gemini Interactions Orchestrator ve E2E sözleşmesi.
- PR #25 — NPC Personality Engine V1; Anlatı Yönetmeni V1 talimatlarının oyuncuya dönük anlatıcıya bağlanması dâhil.
- PR #26 — V4 yazma adaptörünün eski/alternatif entegrasyon PR'ı.
- PR #27 — PR #25 tabanından gelen daha güncel V4/NPC entegrasyon dalı.
- PR #28 — mevcut S-02 arayüzünü kullanan, izole test projesine bağlı Efe oyuncu köprüsü.
- PR #21 — Gemini smoke adaptörü; tam oyun entegrasyonunun yerine geçmez.

PR #26 ve #27 ayrı ayrı ana dala alınmamalı. PR #27'nin PR #25 üzerine kurulu güncel birleşik hat olduğu PR açıklamasında belirtiliyor; PR #26'nın bununla çakışma/eskilik durumu diff karşılaştırmasıyla kesinleştirilmeden birleştirilmemeli.

### Ana dala göre uzak dalların gerçek farkı

GitHub commit karşılaştırmasında aşağıdaki mesafeler görüldü (denetim anındaki `main` başlığına göre):

| Dal | Ana dala göre | Yorum |
|---|---:|---|
| `feature/npc-personality-engine-v1` | 142 ahead / 2 behind | Gateway, Orchestrator, NPC profili, Anlatı Yönetmeni ve test dosyaları aynı büyük geliştirme zincirinde. |
| `feature/gm-v4-npc-personality-integrated-20261224` | 158 ahead / 2 behind | V4 adaptörü eklenmiş daha ileri birleşik hat; #27 ile eşleştirilmeli. |
| `feature/efe-player-npc-test-existing-ui-20261224` | 180 ahead / 2 behind | Efe mevcut arayüz test sunucusu ve player bridge eklerini de içeriyor; test-only sınırları var. |
| `test/gemini-engine-e2e-contract-20261222` | 81 ahead / 2 behind | İlk Gateway/Orchestrator test zinciri. |
| `feature/gm-context-gateway` | 30 ahead / 2 behind | Gateway ve narrator adapter dosyaları. |
| `feature/gemini-edge-adapter` | 9 ahead / 2 behind | Daha küçük Gemini smoke/adapter öncülü. |
| `research/spell-library` | 304 ahead / 22 behind | Büyük 2014 büyü araştırması, şema, batch, envanter ve doğrulama dosyaları; ana dala aktarılmamış. |
| `feature/spell-factory-v1` | 173 ahead / 22 behind | Spell Factory ve büyü araştırma dosyalarının bir bölümü. |
| `cloud/map-engine-handoff` | 1 ahead / 22 behind | Sahne/harita motoru kaynakları ve teknik devir dosyası. |
| `feature/death-saves-2014` | 87 ahead / 10 behind | Ölüm kurtulmaları entegrasyonu ve S-02 uyarlamaları. |
| `work/combat-rules-engine-v1` | 0 ahead / 20 behind | Bu uzak dalın `main`e göre benzersiz commit'i yok; ayrı bir teslimat olarak kabul edilemez. |
| `fix/s02-roll-permit-handoff` | 6 ahead / 2 behind | Tek tıkla zar izni teslimatı. |

Bu mesafeler tek başına güvenli birleştirme kararı değildir. Özellikle 100+ commit geride/ileride görünen özellik dalları topluca merge edilmemeli; içerdikleri dosyalar ve test-only parçalar seçilerek tek kanonik entegrasyon hattı oluşturulmalıdır.

### Diğer bekleyen modüller

- PR #2 / #12 / #22 — 2014 büyü kataloğu, erişim araştırması ve Spell Factory; araştırma/veri hazırlığıdır, tek başına uygulama çalışma zamanı entegrasyonu değildir.
- PR #3 — Cloud Mekân ve Harita Motoru teslimatı; taslak/açık.
- PR #13 — 2014 ölüm kurtulmaları; taslak/açık, eski HP yollarının tümü taşınmış değil.
- PR #15 — Sahne Motoru için test iş akışı; motor entegrasyonunun kanıtı değildir.
- PR #18 — NPC bilgi sınırı ve diyalog doğallığı; açık.
- PR #19 / #20 — GM zar isteği ve tek tıkla S-02 yetkili zar akışı; açık.
- `work/combat-rules-engine-v1` dalı mevcut; bunun ana dala ve canlı oyun akışına entegrasyonu bu denetimde doğrulanmadı.
- V5 henüz oluşturulmadı. Spell Engine V1, kullanıcı tarafından teyit edildiği üzere V5 mimarisini bekleyen ayrı teslimattır; V4'te eksik entegrasyon olarak sınıflandırılmamalıdır.

### 2.1 Ayrı paketler ve GitHub'da bulunamayan parçalar

- `cloud/map-engine-handoff` dalında `gm_scene/gm_scene_engine.js`, testler, örnek sahne ve teknik devir DOCX'i var; ana dala alınmamış.
- `feature/death-saves-2014` dalında ölüm kurtulmaları kodu, HTML köprüsü, SQL migration ve testler var; ana dala alınmamış.
- `gm-masasi-narrative-engine` ve `gm-masasi-spell-engine` adlı ayrı GitHub depoları, bağlı GitHub aramasında bulunamadı. Bu sonuç depoların hiç var olmadığını kanıtlamaz; yalnızca bu oturumdaki GitHub bağlantısıyla erişilebilir repo olarak doğrulanamadıklarını gösterir.
- Kullanıcının teyidine göre Spell Engine V1, V5 mimarisini bekleyen ayrı pakettir; V4'e eksik özellik diye taşınmamalı.
- Lore Weaver, LoreMap, Loom tetikleyicileri ve undo/timeline için erişilebilir GitHub dalı/PR/kod eşleşmesi bulunamadı. Bunlar yerel veya başka bir çalışma alanındaki teslimat olabilir; yerel klasör envanteri yapılana kadar **KONUMU DOĞRULANMADI** olarak kalmalıdır.

## 3. Şu anki gerçek durum

**Gemini hattı tamamen kayıp değil:** Orchestrator, Gateway, NPC Personality ve oyuncu köprüsünün çalışan dağıtımları izole test projesinde mevcut.

**Ancak ana oyun hattına taşınmış değil:** Ana dal HTML'i bu fonksiyonları çağırmıyor ve veri taşıyan Supabase projesinde Edge Function bulunmuyor.

Bu nedenle iki gün önce görülen Gemini başarısı, izole test altyapısındaki gerçek bir ilerlemeydi; fakat mevcut ana istemci + veri taşıyan Supabase projesine uçtan uca entegrasyon olarak henüz tamamlanmış değil.

## 3.1 Kanonik Gemini entegrasyon zinciri

Commit karşılaştırmalarıyla doğrulanan dal ilişkisi:

- `test/gemini-engine-e2e-contract-20261222` → `feature/npc-personality-engine-v1`: 61 commit ilerleme, geride commit yok.
- `feature/npc-personality-engine-v1` → `feature/gm-v4-npc-personality-integrated-20261224`: 16 commit ilerleme, geride commit yok. Bu 16 commit V4 adaptörü, NPC kişilik kabul testleri, Anlatı Yönetmeni sözleşme testi ve ilgili migration'ları ekliyor.
- `feature/gm-v4-npc-personality-integrated-20261224` → `feature/efe-player-npc-test-existing-ui-20261224`: 22 commit ilerleme, geride commit yok. Bu son katman Efe için test sunucusu, mevcut HTML'e test adaptörü ve localhost/test-only player bridge ekliyor.

Bu nedenle önerilen kaynak zinciri **#25 → #27**. PR #25 önce ana dal tabanına alınmalı; ardından #27'nin tam diff'i #25'e göre değerlendirilerek alınmalı. PR #26'nın eski adaptör dalı #27 ile aynı dal değil; iki dal birbirinden ayrışmış (77 commit fark/1 commit geride) olduğundan #26 ve #27 birlikte merge edilmemeli.

PR #23/#24'teki Gateway/Orchestrator kaynakları ve testleri daha sonraki #25 dalında zaten mevcut ve geliştirilmiş durumda. Bunları ayrıca merge etmek çakışma/tekrar riski taşır. PR #21 smoke adapter'ı da #25 dalındaki `gm-narrator` dosyalarıyla karşılaştırılmadan ayrı teslimat sayılmamalı.

PR #28'in tüm dalı canlıya taşınmamalı: #28'deki localhost server, sabit test odası, test kullanıcı allowlist'i ve local-origin CORS şartları Efe testine özgü. Yalnızca normal GM/oyuncu arayüzüne uyarlanmış, yapılandırılabilir ve gerçek oda üyeliğiyle yetkilendirilen güvenli bağlantı tasarımı alınmalı.

## 4. Kurtarma sırası — sıfır veri kaybı, tek ana proje

1. **Kaynağı sabitle:** `gm-masasi-cloud/main` ve gerçek oyun verisini taşıyan Supabase projesini koru. Yerel HTML'in ayarlarda hangi Supabase URL'sini kullandığı doğrulanmadan canlı proje adı kesinleştirilmesin.
2. **Envanteri tamamla:** Her motor için kaynak dosya/branch/PR, sürüm, veri şeması, Edge Function/RPC, arayüz çağrı noktası ve test kanıtı tek tabloda tutulmalı. Yerel bilgisayar klasörleri bu bulut denetiminden çıkarılamaz; bu kısım yerel envanter aşamasında okunmalı, silme yapılmamalı.
3. **Tek Gemini teslimat hattı seç:** PR #25 → güncel #27 → #23 Gateway → #24 Orchestrator → #28 mevcut UI/oyuncu köprüsü bağımlılıkları ve gerçek dosya diff'leri üzerinden tek zincire indirilmeli. #26 ve #21 ancak diff ve ihtiyaç denetiminden sonra karar verilmeli.
4. **Testten ana projeye geçiş:** Test projesindeki migration ve fonksiyon sürümleri, canlı veri projesinin mevcut şemasıyla karşılaştırılmalı. Migration'lar önce yedeklenmiş/geri alınabilir planla hazırlanmalı; test edilmeden canlıya uygulanmamalı.
5. **Normal arayüz kabulü:** Aynı ana GM HTML'i ve normal oyuncu arayüzüyle GM + en az bir gerçek oyuncu oturumu; Gemini turu, V4 tek yazım/makbuz, yayınlanan GM yanıtı, NPC özel profil okuması, gizli bağlam sızıntısı, yenileme/tekrar deneme ve eski V4 özellikleri uçtan uca sınanmalı.
6. **Diğer motorları aynı standarda bağla:** Hikâye, Anlatı Yönetmeni, Anlatıcı, NPC, Lore Weaver/LoreMap, Sahne, Harita, Savaş, büyü, ekonomi ve envanter için aynı kaynak → veri → entegrasyon → arayüz → test zinciri tamamlanmalı.
7. **V5'i ayrı kontrollü aşama olarak başlat:** V5 henüz varmış gibi davranılmamalı. Spell Engine ve hazır V5 bileşenleri kaybolmadan saklanmalı; V5 oluşturulduğunda V4 davranış sözleşmeleri ve regresyon paketi korunarak entegre edilmeli.

## 5. Tamamlanma ölçütü

Hiçbir motor yalnızca dosya, dal, PR veya ACTIVE Edge Function bulunduğu için "entegre" sayılmaz. Her bileşenin:
- ana depoda kanonik kaynak konumu,
- doğru Supabase proje/şema/migration karşılığı,
- gerçek istemci çağrı bağlantısı,
- ilgili otomatik testleri,
- GM + oyuncu normal arayüzünde uçtan uca kabul kanıtı,
- V4 regresyon sonucu

bulunmadan durumu **BEKLEMEDE / DOĞRULANMADI** olarak kalır.

---

**Önemli sınır:** Bu kayıt GitHub ve Supabase bulut kaynaklarından oluşturulmuştur. Kullanıcının Windows bilgisayarındaki tüm klasörleri, açık PowerShell oturumlarını, yerel değişiklikleri veya kullanıcı tarafından seçilmiş tarayıcı Supabase ayarını görmez. Yerel klasör temizliği bu bilgiler olmadan yapılmamalıdır.
