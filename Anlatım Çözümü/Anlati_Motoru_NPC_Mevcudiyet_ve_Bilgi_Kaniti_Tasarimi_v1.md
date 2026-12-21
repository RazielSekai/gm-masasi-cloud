# GM Masası — NPC Mevcudiyeti ve Bilgi Edinme Kanıtı Tasarımı V1

**Çalışma dalı:** `research/narrative-audit-harness`  
**Durum:** Tasarım önerisi; henüz uygulama veya SQL değişikliği değildir.  
**Kapsam:** Sahne NPC listesinin güvenilir oluşturulması, NPC'nin bilgi edinmesinin kanıta bağlanması ve bu sürecin mevcut GM_UPDATE_V4 akışıyla uyumlu tutulması.

---

## 1. Karar özeti

İki sorunu birbirinden ayırmalıyız:

1. **Mevcudiyet:** Bir NPC bu sahnede gerçekten bulunuyor mu?
2. **Bilgi edinimi:** Bu NPC, belirli bir bilgiyi bu turda gerçekten gördü, duydu, okudu veya kendisine anlatıldığı için öğrendi mi?

Bir NPC adının veya konumunun sahne metninde geçmesi bu iki sorudan hiçbirini tek başına kanıtlamaz.

Önerim:

- Sahne mevcudiyetini serbest metin eşleşmesinden değil, sahneye bağlı yapılandırılmış durumdan üret.
- NPC'nin bilgi edinimini anlatı metnindeki dağınık kelimelerle değil, belirli NPC'ye ve belirli bilgiye bağlı tek bir kanıt kaydıyla doğrula.
- Bilgi edinme kanıtı belirsizse sunucu tarafında yeni bilgi kaydı oluşturma; durumu belirsiz bırak ve inceleme gerektir.
- Bağlam okuma işlemini oda genelindeki tek bir değişkeni güncelleyen yan etkili bir işlem olmaktan çıkar. Her V4 aktarımını kendi bağlam görüntüsüne bağla.
- Önce mevcut V4 ayrıştırıcısını, SQL fonksiyonunu ve tabloları doğrula. Yeni alan veya tabloya ancak mevcut yapının bunu temsil edemediği kanıtlanırsa karar ver.

**Şu aşamada uygulamaya veya SQL'e değişiklik yapılmamalı.** Bu belge sonraki düzeltme için tasarım ve kabul ölçütü sağlar.

## 2. Kaynakta doğrulanan mevcut davranış

GitHub'daki `Anlatım Çözümü/A16_33_6_Anlati_Yonetmeni_PROTOTIP.html` dosyasında şu davranışlar görülüyor:

### 2.1 NPC seçim mantığı

`narrativeSceneNpcIdsV1(memory)` şu kaynaklardan NPC kimliği ekliyor:

- Savaş sırasındaki NPC aktörleri.
- NPC kaydındaki `in_scene`, `is_present`, `present` veya `scene_presence === 'present'` gibi açık işaretler.
- NPC adının mevcut sahne metninde geçmesi.
- NPC'nin `location` veya `last_location` alanının mevcut sahne metninde geçmesi.

Sonuç `slice(0, 8)` ile ilk sekiz kayda indiriliyor.

İlk iki kaynak yapılandırılmış işaretlerdir; yine de açık işaretlerin hangi sahneye ve hangi tura ait olduğu kaynakta garanti edilmiyor. Son iki kaynak ise yanlış pozitif üretmeye açıktır. Örneğin oyuncular Velmora'da bir handa Elyra'dan söz ederse Elyra orada bulunmadığı hâlde sahne NPC'si seçilebilir. NPC kaydının konumu Velmora ise şehir adının geçmesi de aynı hatayı doğurabilir.

**Karar:** Ad ve konum metni mevcudiyet kanıtı olmamalıdır. Bu iki eşleşme kaldırılmalıdır.

### 2.2 Bağlam okuma çağrısı

`fetchNarrativeContextV1()`, istemcide seçilen NPC kimliklerini `dnd_get_narrative_context_v1` RPC'sine `p_npc_ids` olarak gönderiyor.

Test dalındaki denetim betiği ve bağımsız denetim raporu, bu RPC'nin `narrative_session_state.active_scene_npc_ids` alanını güncellediğini bildiriyor. Böylece adı “get context” olan okuma çağrısı aynı zamanda oda düzeyindeki aktif NPC durumunu yazıyor.

Bu davranış iki sekmenin veya iki farklı aktarım hazırlığının birbirinin NPC listesini ezmesi riskini yaratır. SQL migration bu depoda bulunmadığından, fonksiyonun tam transaction/lock davranışı bu belgede bağımsız olarak doğrulanmış değildir. Bu bulgu SQL kaynağıyla ayrıca doğrulanmalıdır.

### 2.3 Bilgi edinme yönlendirmesi

V4 paketindeki kısa kurallar, `npc_knowledge_updates` için NPC'nin yalnızca sahnede gerçekten öğrendiği ve mevcut ipucu kimliği bulunan bilgilerin gönderilmesini istiyor. Ayrıca anlatıda NPC adı, ipucu başlığı ve duyma/öğrenme/görme eyleminin açıkça belirtilmesini söylüyor.

Bu, modele yararlı bir hatırlatmadır; ancak sunucu açısından anlam kanıtı değildir. NPC adı, ipucu adı ve öğrenme fiili birbirinden bağımsız cümlelerde bulunabilir. Metinsel eşleşme, o NPC'nin o bilgiyi edindiğini kanıtlamaz.

Bağımsız denetim raporu, mevcut SQL'deki bilgi edinme doğrulamasının genel yanıt metninde NPC adı, ipucu başlığı ve öğrenme fiili aradığını bildiriyor. SQL migration dosyası GitHub deposundaki bu çalışma dalında bulunmadığından, uygulama öncesi ilgili fonksiyon canlıya alınmış migration ile birebir karşılaştırılmalıdır.

### 2.4 Bağlam bütçesi

NPC bağlamı önce özel gündem ve bilinen/bilinmeyen bilgi referansları açısından sıkıştırılıyor; sonra bağlamdaki NPC sayısı dört kayda düşürülebiliyor. Bu kısaltma anlatı bağlamının tamamını değil, modele sunulan ayrıntıyı etkiler.

Mevcudiyet listesi ile anlatı için ayrıntılı profili aynı liste olarak kullanmamalıyız. Bir sahnede çok sayıda NPC bulunabilir; hepsinin ayrıntılı geçmişini pakete koymak zorunda değiliz. Ancak bağlamdan çıkarılan NPC'nin gizli bir bilgiyi öğrenmesine de izin verilmemelidir.

### 2.5 Paketin üretilmesi

`renderGM()` önizlemesi `buildPacketSectionsV4(pendingV4InventoryBatch)` yolunu kullanıyor. `copyPacket()` ise envanter farkını ve anlatı bağlamını sunucudan alıp `buildPacketSectionsV4(..., narrativeContext)` çağırıyor.

Bu fark, önizleme ile kopyalanan paketin aynı bağlam görüntüsünü göstermeyebileceğini doğruluyor. Bu sorun bu tasarımın doğrudan kapsamı değil; fakat her aktarımın tek bir sabit bağlam görüntüsüne sahip olması ihtiyacını güçlendiriyor.

## 3. Hedef güvenlik kuralları

Aşağıdaki kurallar değişmez kabul edilmelidir:

1. NPC'nin adı, lakabı, mesleği veya konumu sahnede anıldığı için orada bulunduğu varsayılmaz.
2. Aynı şehirde olmak aynı odada, aynı sokakta veya oyuncuların yanında olmak değildir.
3. Geçmiş sahnede bulunmak mevcut sahnede bulunmak anlamına gelmez.
4. Bir NPC'nin bir olayı bilmesi, o olayın başka bir NPC tarafından bilinmesini sağlamaz.
5. Bir NPC'nin bir olayı görmesi veya duyması, olayın tüm gizli ayrıntılarını bildiği anlamına gelmez.
6. Bir NPC'nin çıkarım yapması, çıkarımını nesnel gerçek olarak öğrendiği anlamına gelmez.
7. Belirsiz kanıt otomatik olarak doğru kabul edilmez.
8. Bilgi güncellemesi yalnızca o turdaki ilgili olaya, NPC'ye ve bilgi referansına bağlanır.
9. Sunucu doğrulaması anlatıcı metninden bağımsız, kimlik ve referans kontrollü olmalıdır.
10. V4 mekanik güncellemeleri ve mevcut idempotency/receipt kuralları değişmeden korunmalıdır.

## 4. Önerilen NPC mevcudiyet modeli

### 4.1 Mevcudiyet durumları

Tasarımda her NPC için aşağıdaki durumlardan biri kullanılmalı:

| Durum | Anlamı | Sahne anlatısında kullanım |
|---|---|---|
| `present` | Bu sahnede bulunduğuna dair güncel yapılandırılmış kanıt var | Doğrudan etkileşim ve tanıklık mümkün; yine de duyuş/görüş ayrıca kanıtlanır |
| `nearby` | Yakın bölgede olduğu biliniyor, fakat sahnede olduğu doğrulanmamış | Kendiliğinden konuşamaz; gizli konuşmaları duyduğu varsayılmaz |
| `absent` | Bu sahnede olmadığı biliniyor veya ayrıldığı kaydedilmiş | Sahne NPC'si değildir |
| `unknown` | Yeterli güncel kanıt yok | Oradaymış gibi yazılmaz; önemliyse GM'den netleştirme istenir |

`unknown` bir hata değildir. Sahne verisi yetersiz olduğunda güvenli sonuç budur.

### 4.2 Mevcudiyet kanıtlarının önceliği

Önerilen öncelik sırası:

1. **Aynı sahneye bağlı açık mevcudiyet kaydı:** NPC kimliği, sahne kimliği/sürümü, durum, kaynağı ve başlangıç turu birlikte bulunur.
2. **Geçerli savaş katılımcısı:** Aktif savaş sırasındaki NPC, savaş bağlamında sahnede kabul edilir. Bu yalnız savaş katılımcısı olarak kaydedildiği sürece geçerlidir.
3. **Bu turda doğrulanmış giriş/çıkış olayı:** NPC'nin sahneye girdiği veya sahneden ayrıldığı yapılandırılmış olay.
4. **Eski/kaynağı belirsiz işaret:** `in_scene: true` gibi, fakat hangi sahneye ait olduğu belli olmayan eski alan. Geçiş döneminde yalnızca “mevcudiyet belirsiz” olarak işaretlenebilir; gizli bilgi öğrenme yetkisi vermez.

Şunlar hiçbir zaman mevcudiyet kanıtı değildir:

- NPC adının sahne metninde geçmesi.
- NPC'nin kayıtlı şehir veya mekânının sahne metninde geçmesi.
- Oyuncunun o NPC'den söz etmesi.
- NPC'nin geçmişte o bölgede bulunmuş olması.
- Başka bir NPC'nin o NPC'den söz etmesi.

### 4.3 Sahne kimliği ve geçerlilik süresi

Mevcudiyet işareti kalıcı NPC profiline ait olmamalı; sahneye bağlı geçici durum olmalıdır.

Tercih edilen kayıt kavramsal olarak şu bilgileri taşır:

- `npc_id`
- `scene_id` veya eşdeğer `scene_revision`
- `status` (`present`, `nearby`, `absent`)
- `source_event_id` veya açık GM mevcudiyet kaynağı
- `since_turn`
- `updated_at`

Bu bir şema talimatı değildir. Önce mevcut NPC JSON kayıtlarının, hafıza yamasının ve `narrative_session_state` tablosunun aynı bilgiyi zaten taşıyıp taşımadığı incelenmelidir.

Sahne değişince eski sahneye bağlı mevcudiyet geçersiz olmalıdır. Eski `present` işareti yeni sahneye otomatik taşınmamalıdır.

### 4.4 Sekiz NPC sınırı

Mevcut kodun ilk sekiz kimliği sessizce seçmesi yeterli değildir.

İki ayrı kavram tutulmalı:

- **Mevcudiyet/erişim listesi:** O sahnede bulunduğu kanıtlanmış NPC kimliklerinin tam listesi.
- **Ayrıntılı anlatı bağlamı:** Bütçeye göre modele kişiliği, gündemi ve ilişkileriyle ayrıntılı sunulan NPC'ler.

Ayrıntılı bağlamda sekiz NPC sınırı korunacaksa seçim deterministik önceliklerle yapılmalı: doğrudan etkileşilen NPC, bu turun hamlesinin hedefi, aktif savaş katılımcısı, sahnenin ana NPC'leri. Liste kısaltıldığında hangi NPC'lerin ayrıntısının çıkarıldığı açıkça belirtilmeli.

Ayrıntısı aktarılmayan NPC, yalnızca mevcudiyet listesinde bulunduğu için yeni gizli bilgi öğrenmiş sayılmamalı. Öğrenme işlemi için o NPC'ye bağlı yeterli maruziyet kanıtı da bulunmalıdır.

## 5. Önerilen bilgi edinme kanıtı modeli

### 5.1 Olay, maruziyet ve bilgi birbirinden ayrılmalı

Üç farklı kavram var:

- **Olay:** Dünyada gerçekten gerçekleşmiş ve oyun sistemince kesinleşmiş şey.
- **Maruziyet:** Belirli NPC'nin bu olayın hangi bilgisini hangi kanaldan algıladığı.
- **Bilgi/yorum:** NPC'nin artık bildiği olgu veya olay hakkında geliştirdiği kişisel çıkarım.

Örneğin Lorian, Elyra'ya Mavi Defter'den söz edebilir. Elyra'nın bunu duyması ve anlaması ayrı bir maruziyet olayıdır. Elyra'nın defterin içeriğini doğru anlaması ise ayrıca doğrulanmalıdır. Yakındaki Korven bu konuşmada bulunmadıysa bilgi edinmez.

### 5.2 Maruziyet kanalları

| Kanal | Kanıt gereksinimi | Not |
|---|---|---|
| `told` / doğrudan anlatıldı | Bilginin belirli NPC'ye söylendiği açıkça belirtilmeli | Oyuncunun niyet beyanı tek başına konuşmanın gerçekleştiğini kanıtlamaz; sahne sonucu bunu doğrulamalı |
| `heard` / duydu | NPC'nin sahnede bulunduğu ve sözün ona duyurulduğu doğrulanmalı | Fısıltı veya özel konuşma otomatik olarak herkese açık sayılmaz |
| `saw` / gördü | NPC'nin sahnede bulunduğu ve ilgili olayın görünür olduğu doğrulanmalı | Görünen eylem, eylemin gizli nedeni veya içeriğini kanıtlamaz |
| `read` / okudu | NPC'nin belge/yazı içeriğine eriştiği açıkça doğrulanmalı | Belgenin yalnızca odada bulunması yeterli değildir |
| `inferred` / çıkardı | NPC'nin elindeki önceki bilgilerden makul bir çıkarım yaptığı belirtilmeli | Nesnel bilgi değil, NPC inancı/yorumu olarak tutulmalı |

### 5.3 Kanıt kaydının bağlanması

Yeni bilgi edinme kaydı kavramsal olarak tek bir nesne olmalı. NPC, bilgi ve kanıt birbirinden bağımsız metin parçaları olarak eşleştirilmemeli.

Önerilen mantıksal içerik:

- `event_id`: Kanıtın bağlı olduğu olay kimliği.
- `turn_no`: Olayın gerçekleştiği tur.
- `scene_id` veya `scene_revision`.
- `npc_id`: Bilgiyi edinen tek NPC.
- `fact_ref`: Mevcut hafızadaki kararlı ipucu/bilgi referansı.
- `channel`: `told`, `heard`, `saw`, `read` veya `inferred`.
- `source_actor_id`: Bilgiyi veren veya olayı gerçekleştiren aktör; biliniyorsa.
- `audience_npc_ids`: Bilginin yöneltildiği NPC'ler; yalnızca açıkça biliniyorsa.
- `result`: `confirmed`, `ambiguous` veya `rejected`.

Bu yapı bir öneri şemasıdır. Mevcut `narrative_knowledge`, olay makbuzları veya V4 `ne` alanlarının aynı ilişkiyi zaten temsil edip etmediği SQL ve ayrıştırıcı üzerinden doğrulanmadan tablo/alan oluşturulmamalıdır.

### 5.4 Sunucu kabul kuralları

Yeni bilgi kaydı ancak şu kontrollerin tamamı sağlanıyorsa kabul edilmelidir:

1. `npc_id` geçerli ve aynı oda/kampanyaya ait.
2. `fact_ref` mevcut, kararlı ve güncel bir bilgi referansı.
3. `event_id` aynı oda ve aynı tur bağlamında geçerli.
4. Olay, hedef NPC'nin mevcudiyet kaydıyla uyumlu.
5. Maruziyet kanalı olay türüyle uyumlu.
6. Bilginin hedef kitlesi/duyulabilirliği başka NPC'leri yanlışlıkla kapsamaz.
7. Aynı kanıt daha önce işlenmişse tekrar uygulanmaz.
8. Kanıt belirsizse bilgi edinimi reddedilir veya insan incelemesine bırakılır; sessizce kabul edilmez.

**Önemli sınır:** Serbest anlatı metninin anlamını SQL regex'iyle kesin olarak kanıtlamak mümkün değildir. Modelin “Elyra duydu” demesi faydalı bir öneridir; fakat sunucu açısından kanıt, yapılandırılmış olay kaydı ve onun hedef NPC'sine bağlı maruziyettir.

### 5.5 Çıkarım ile gerçek bilgi

NPC'nin yanlış anlaması veya şüphelenmesi hikâye açısından değerli olabilir. Bu nedenle her çıkarım gerçek bilgi olarak yazılmamalı.

Örneğin Elyra, Lorian'ın Mavi Defter'den söz etmesini onun defteri gördüğü şeklinde yorumlayabilir. Bu, “Elyra Mavi Defter'in içeriğini biliyor” anlamına gelmez. İnanç/şüphe ayrı ve NPC'ye özel tutulmalıdır.

## 6. V4 uyumluluğu ve aktarım bağlamı

### 6.1 V4 dış zarfı korunmalı

- `GM_UPDATE_V4` başlangıç/bitiş işaretleri korunur.
- Mevcut tur, oda, hafıza revizyonu, envanter makbuzu ve idempotency kuralları korunur.
- Mekanik değişiklikler anlatı metninden bağımsız kalır.
- Mevcut istemcinin okuyamadığı zorunlu yeni alan eklenmez.
- Yeni bilgi kanıtı gereksinimi uygulanmadan önce V4 HTML ayrıştırıcısı ve SQL RPC birlikte incelenir.

Mevcut `npc_knowledge_updates` şekli yeterli kanıt taşıyamıyorsa, çözüm sessizce yeni JSON anahtarı eklemek değildir. Önce aynı V4 zarfı içinde geriye dönük uyumlu isteğe bağlı bir kanıt alanının parser ve SQL tarafından birlikte kabul edilip edilmeyeceği tasarlanır. Eski istemcilerden gelen kanıtsız bilgi güncellemeleri güvenli biçimde reddedilmeli veya beklemeye alınmalıdır.

### 6.2 Bağlamı belirli bir aktarım isteğine bağlama

Oda genelindeki `active_scene_npc_ids` değerini her bağlam okumasında değiştirmek yerine her aktarımın kullandığı bağlam görüntüsü sabitlenmelidir.

Tercih edilen mantık:

1. Uygulama sahne kimliği/sürümü, tur numarası, hafıza revizyonu, oyuncu hamleleri ve sahne mevcudiyet listesini tek bir tutarlı anlık görüntü olarak toplar.
2. Sunucu bu anlık görüntüye bağlı opak bir bağlam makbuzu üretir veya mevcut güvenli makbuz yapısını yeniden kullanır.
3. Model paketi bu bağlam kimliğiyle ilişkilendirilir.
4. V4 yanıtı uygulandığında sunucu aynı bağlam makbuzunu doğrular: oda, tur, hafıza revizyonu, sahne sürümü, NPC listesi ve süresi.
5. Başka sekmenin sonradan hazırladığı bağlam, önceki aktarımın NPC listesini ezemez.
6. Süresi geçmiş veya sahne sürümü uyuşmayan aktarım, güncel veriye göre yeniden hazırlanır; bilgi güncellemesi uygulanmaz.

Önce mevcut V4 `request_id` alanının ve makbuz tablolarının bu bağlamı bağlamak için kullanılıp kullanılamadığı incelenmelidir. Uygunsa protokol değişikliği gerekmeden yeniden kullanılabilir. Uygun değilse yeni alan/RPC/tablo gereksinimi ayrı bir V4.1 uyumluluk tasarımı olarak sunulmalıdır.

Okuma RPC'sinin kalıcı durum yazması kaldırılmalı veya açıkça ayrı bir bağlam-makbuzu oluşturma işlemine ayrılmalıdır. Salt-okunur bağlam sorgusu oda genelindeki aktif sahne listesini yan etki olarak değiştirmemelidir.

## 7. Uygulama sırası

### Aşama 0 — Eksik kaynakların doğrulanması

Uygulamadan önce şu dosyalar/kanıtlar edinilmeli:

- Gerçek A16.33.6 prototipinin tam sürümü ve SHA-256.
- `dnd_get_narrative_context_v1` ve `dnd_apply_gm_update_v4` fonksiyonlarının kurulu sürümünü içeren SQL migration.
- `narrative_session_state`, `narrative_knowledge` ve mevcut receipt/event tablolarının şeması.
- HTML'deki V4 yanıt şablonu ve `npc_knowledge_updates` ayrıştırma/doğrulama kodu.
- Kullanılan Supabase migration sırası ve canlı sürüm doğrulaması; canlı DB'ye yazmadan, yalnızca salt-okunur şema/versiyon kontrolü.

Bu aşama bitmeden SQL tasarımının mevcut kurulumla uyumlu olduğu iddia edilmemeli.

### Aşama 1 — İstemci sahne seçimini güvenli hâle getirme tasarımı

- Ad ve konum eşleşmesini mevcudiyet ölçütü olmaktan çıkar.
- Güncel sahneye bağlı açık mevcudiyet kaydını esas al.
- Savaş katılımcısını ayrı kaynak olarak koru.
- Sahne kimliği/sürümü olmayan eski işaretleri belirsiz olarak sınıflandır.
- Sekiz NPC sınırını sessiz kesme olarak uygulama; seçim ve çıkarılan kayıtları raporla.
- Testlerde “adı geçti ama yok”, “aynı şehirde ama yok”, “geçmiş sahnede vardı”, “bu tur sahneye girdi”, “bu tur sahneden çıktı” senaryolarını kullan.

### Aşama 2 — Bağlam ve makbuz tutarlılığı

- İki sekme/iki kopyalama isteği için eşzamanlılık testi ekle.
- Aynı aktarımın bağlamını tekil makbuza bağla.
- Salt-okunur bağlam sorgusunun oda durumunu değiştirmediğini doğrula.
- Eski tur veya eski hafıza revizyonundan gelen makbuzun reddedildiğini doğrula.

### Aşama 3 — Bilgi maruziyeti ve öğrenme kanıtı

- Belirli NPC + belirli fact_ref + belirli event_id birlikteliği kur.
- Özel konuşmanın yalnızca hedef NPC'ye, açık konuşmanın ise yalnızca doğrulanmış sahne kitlesine aktarılmasını test et.
- Görme, duyma, okuma ve doğrudan anlatılma kanallarını ayır.
- Çıkarım/şüpheyi gerçek bilgiye dönüştürme.
- Kanıtsız, belirsiz, tekrarlanan veya başka odaya ait referansları reddet.

### Aşama 4 — V4 regresyonu ve kontrollü pilot

- Eski ve yeni istemcinin aynı V4 yanıtını nasıl işlediğini doğrula.
- Mekanik işlemlerin tek sefer uygulanmasını doğrula.
- Anlatı başarısız olduğunda mekanik işlemin yeniden uygulanmadığını doğrula.
- Önce yalnız deneysel dalda test et.
- Ayrı açık onay olmadan main, canlı HTML veya Supabase migration değiştirme.

## 8. Zorunlu regresyon senaryoları

| Senaryo | Beklenen sonuç |
|---|---|
| Sahne metninde Elyra adı geçiyor; oyuncular handa | Elyra sahneye eklenmez |
| Sahne “Velmora” diyor; NPC'nin konumu Velmora | NPC otomatik olarak sahnede sayılmaz |
| Elyra önceki turda atölyedeydi; sahne değişti | Eski mevcudiyet geçersiz |
| Elyra bu sahneye yapılandırılmış giriş olayıyla geldi | Yalnız bu sahne/sürüm için `present` |
| Elyra sahneden ayrıldı | Sonraki gizli konuşmaları duymaz |
| Aktif savaştaki Korven savaş listesinde | Savaş bağlamında mevcut |
| Lorian Mavi Defter'i Elyra'ya fısıldıyor | Elyra öğrenebilir; başka NPC'ler öğrenmez |
| Lorian sırrı genel odaya söylüyor | Yalnızca doğrulanmış mevcut ve duyabilir NPC'ler öğrenebilir |
| Korven başka odada, NPC adı anlatıda geçiyor | Korven bilgi edinmez |
| Elyra belgeyi görmeden belgenin adı anılıyor | Belge içeriğini öğrenmez |
| Elyra bir olaydan yanlış sonuç çıkarıyor | Çıkarım olarak kalır; nesnel bilgi kaydı olmaz |
| İki sekme aynı tur için farklı bağlam alıyor | Birbirlerinin bağlam/makbuz kayıtlarını ezmez |
| İlk aktarım hazırlanmışken hafıza revizyonu değişiyor | Eski bağlam makbuzu geçersiz olur |
| Aynı V4 yanıtı tekrar uygulanıyor | Öğrenme ve mekanik güncelleme ikinci kez uygulanmaz |
| NPC ayrıntısı bütçe nedeniyle çıkarıldı | Bu NPC'ye yeni bilgi edinimi otomatik onaylanmaz |
| Dokuz NPC mevcut | Liste sessizce kesilmez; seçim/eksiltme açıkça raporlanır |

## 9. Açık sorular ve sınırlar

Aşağıdaki sorular gerçek SQL ve ayrıştırıcı incelenmeden cevaplanamaz:

1. Kurulu `dnd_get_narrative_context_v1` fonksiyonu tam olarak hangi kolonları ve transaction kilitlerini kullanıyor?
2. `narrative_session_state` içinde aktif NPC listesi için sahne sürümü veya tur bilgisi var mı?
3. `narrative_knowledge` kayıtları kaynak olay, tanık ve öğrenme kanalı saklayabiliyor mu?
4. Mevcut makbuz tabloları aktarım bağlamını `request_id` ile ilişkilendirebilir mi?
5. V4 ayrıştırıcısı `npc_knowledge_updates` içinde ek kanıt alanlarını kabul ediyor mu?
6. Canlı Supabase sürümü, GitHub'da incelenen migration ile aynı mı?

Bu sorulara yanıt bulmadan yeni tablo, sütun veya zorunlu V4 alanı önermek erken olur.

## 10. Kabul ölçütleri

Bu tasarım ancak şu koşullar sağlandığında uygulanmaya hazır sayılır:

- Sahne metni ve konum metni eşleşmesi artık NPC mevcudiyeti üretemez.
- Her `present` NPC'nin geçerli bir sahne/sürüm dayanağı vardır.
- Eski sahne işaretleri yeni sahneye taşınmaz.
- Bağlam okuma çağrısı başka bir aktarımın aktif NPC listesini ezemez.
- Her yeni bilgi edinimi tek bir NPC, tek bir fact_ref ve tek bir doğrulanmış olay/maruziyet kanıtına bağlıdır.
- Kanıtsız veya belirsiz bilgi edinimi reddedilir ya da incelemeye bırakılır.
- Özel bilgi yalnızca kanıtlanan hedef kitleye aktarılır.
- V4 mekanik doğrulama, idempotency ve envanter makbuzu davranışı korunur.
- Eski istemci uyumluluğu test edilmeden protokol değişikliği yapılmaz.
- Canlıya geçiş ve SQL migration ayrı açık onay alır.

## 11. Nihai öneri

İlk kod düzeltmesi doğrudan “NPC hafızasını büyütmek” olmamalıdır.

Önce **sahne mevcudiyetini serbest metinden ayır** ve **her aktarımın kullandığı NPC bağlamını sabitle**. Ardından bilgi edinmeyi olay ve maruziyet kanıtına bağla. Böylece anlatıcıya daha fazla talimat eklemek yerine, onun doğru karakterleri ve doğru bilgi sınırlarını görmesini sağlayan sağlam bir temel kurarız.

Bu çalışma dalındaki mevcut denetim testleri başlangıç için değerlidir; ancak SQL migration bu depoda bulunmadığından, sunucu kanıt modelini uygulamaya geçmeden önce gerçek migration dosyasının ve kurulu şemanın ayrıca doğrulanması zorunludur.

**Bu belge yalnızca tasarım teslimatıdır. HTML, SQL, main dalı ve canlı Supabase üzerinde değişiklik yapılmamıştır.**
