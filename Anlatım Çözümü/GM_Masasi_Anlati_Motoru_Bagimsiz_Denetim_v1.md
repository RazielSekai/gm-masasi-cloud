# GM Masası — Anlatı Motoru Bağımsız Denetim ve Çözüm Tasarımı

**Kamil için · 21 Aralık 2026**

## Karar özeti

Elimizde insanın ChatGPT ile yürüttüğü V4 aktarımı, mekanik doğrulama, NPC hafızası ve A16.33.6 ile eklenen sahne yönetmeni talimatı var. Bunlar iyi bir başlangıç. Prototip, anlatıcının davranışını yönlendiriyor fakat sahne planını, olayların tanıklığını veya anlatının doğruluğunu bağımsız olarak doğrulamıyor.

Önce sabit örneklerle çalışan, uygulamadan bağımsız bir **sahne bağlamı ve katkı denetimi test düzeneği** kurmayı öneriyorum. Mevcut aktarımın hangi bilgileri kaybettiğini ve hangi hamleleri birbirine karıştırdığını ölçelim. Ardından aynı verilerle yönetmen talimatını karşılaştırmalı olarak sınayalım. Yeni model bağlantısı, canlı SQL değişikliği veya yeni tablo bu ilk adım için gerekli değil.

En önemli güvenlik bulgusu, NPC'nin bilgi edinmesine ilişkin SQL denetiminin isim, ipucu başlığı ve öğrenme fiilini metnin genelinde araması. Bu eşleşme doğru kişinin doğru bilgiyi öğrendiğini kanıtlamıyor. İkinci önemli bulgu, mekanik işlem başarılıyken anlatı kaydının başarısız olabildiği durumda arayüzün sonucu yeterince açık göstermemesi.

## A. Mevcut sistemin gerçek durumu

### İnceleme kapsamı ve sürüm kimliği

GitHub deposu [RazielSekai/gm-masasi-cloud](https://github.com/RazielSekai/gm-masasi-cloud/tree/main/Anlat%C4%B1m%20%C3%87%C3%B6z%C3%BCm%C3%BC) içindeki main dalı, inceleme sırasında 49d521347ef4e3a29258ef94f86c7b2a2b871875 commit'inde görüldü. Aşağıdakiler Git blob SHA değerleridir. Satır numaraları prototip HTML ve yerel SQL kopyasına aittir.

| Dosya | Kimlik | İnceleme |
|---|---|---|
| README.md | 625941e4cd599ecde5b42f29b1674844e6b26434 | Depodan okundu |
| Cozum_Raporu.md | 39d668ab9daded5bb3bae342ff907def10967e09 | Depodan okundu |
| A16_33_6_Anlati_Yonetmeni_PROTOTIP.html | 943266f510bd43f6ace2258ff7bb98a1c0ab6714 | Depodan okundu |
| build_narrative_prototype.cjs | bf8089cdcf64eba3962aa68da4a53c934d79b896 | Depodan okundu |
| test_narrative_prototype.cjs | fa167f6e42544112835a093aea40d400a96550fd | Depodan okundu |
| GM_Masasi_A16_33_5_GUVENLI_ANLATI_YENIDEN_TABANLAMA.html | 68f730261d4a7b4aa2727d929642cc7a1910f25d | Yerel kaynak, Git blob kimliği |
| A16_32_ANLATI_MOTORU_MIGRATION.sql | bc8a56ee0196adedfed558ccb8752d2c937d1d71 | Yerel kaynak, Git blob kimliği |

Son iki dosyanın depo içindeki kök kopyaları doğrulanamadı. Yerel HTML SHA-256 değeri 1f972e6bd40c13fdfdb7554b9ab904c952babe6e33ec1eb68f5ad7291a5b8d78, SQL değeri 049583e7ae3d61c015318ad035079b740516c0deee28b5583df9ddd4f20f336c. Bu kaynaklar A16.33.5 ve A16.32 olarak adlandırılıyor. Prototip A16.33.6. Sürüm adlarının farklı olması tek başına uyumsuzluk kanıtı değil. SQL'in dayandığı önceki mekanik temel fonksiyonun gövdesi bu migration içinde bulunmuyor. Canlı dağıtımın ve veritabanındaki fonksiyonların bu kopyalarla aynı olduğu doğrulanmadı.

### Veri akışı ve gözlenen davranış

1. HTML oda, karakter, sahne, oyuncu girdileri ve mekanik verileri topluyor. V4 paketini hazırlıyor. Kullanıcı paketi ChatGPT'ye götürüyor ve yanıtı geri getiriyor.
2. narrativeSceneNpcIdsV1 savaş katılımcılarını, açık mevcudiyet işaretlerini ve sahne metnindeki ad veya konum eşleşmelerini kullanıyor. İlk sekiz NPC ile sınırlıyor. 9313–9325. Bir yer adının geçmesi o yerdeki her NPC'nin sahnede olduğunu kanıtlamıyor. Bir ismin başka kelime içinde geçmesi de yanlış seçim üretebilir.
3. fetchNarrativeContextV1, dnd_get_narrative_context_v1 çağrısıyla seçilmiş NPC bağlamını getiriyor. compactNarrativeContextV1 ve formatNarrativeContextV1 gündem, bilgi referansları ve ilişki verilerini kısaltıyor. 9327–9360. SQL'in döndürdüğü önceki NPC tepkileri ve anlatı tonu bu biçimlendiricide aynı kapsamla aktarılmıyor. Referansın kendisi olayın anlaşılır içeriğini her zaman taşımıyor.
4. fitGMUpdatePacketBudgetV1, 9.000 sınırına sığdırmak için arşivi çıkarabiliyor, sohbetleri ve NPC bağlamını kısaltabiliyor, NPC listesini dörde indirebiliyor. 9362–9390. JavaScript length ölçümü UTF-16 birimlerini sayıyor. Anlatı karakter sayımında Array.from kullanılıyor. Dolayısıyla iki ölçüm özellikle bazı emojilerde farklılaşabilir. Sığmama durumu ayrıca ele alınmalı.
5. buildGMStartPacket başlangıç bağlamını hazırlıyor. 9785–9806. Başlangıç yönergesinde yeni yönetmen talimatı bulunmuyor. Normal turda buildPacketSectionsV4 yönetmen metnini ekliyor. 9891–9938. copyPacket güncel envanter, NPC bağlamı ve arşivi alarak bütçeyi uyguluyor. 9989–10006. Önizleme ile kopyalanan paket bu nedenle farklılaşabilir.
6. GM_NARRATIVE_DIRECTOR_V1, 9810–9824, niyet ile sonucu ayırmayı, NPC'nin bilgisine ve kişiliğine uymayı, ölçülü duyusal ayrıntıyı ve farklı tempoları teşvik ediyor. Yaklaşık 540 karakterlik talimat ve 450–900 karakterlik esnek hedef var. 2.500 üst sınırı korunuyor. Bunlar model yönergesi. Ayrı bir planlayıcı veya bağımsız anlatı denetçisi yok.
7. parseGMUpdateReply, 10772–10806 ve devamındaki normalizasyon, V4 bloğunun biçimini ve kimlik/tur gibi alanları denetliyor. applyGMReply, 11145 ve devamı, önizleme, onay ve sunucu çağrısı akışını yürütüyor. Biçim doğrulaması anlatıdaki her cümlenin doğru olduğunu ispatlamıyor.

### Sunucu ve hafıza

SQL 38–95 arasında oturum anlatı durumu, ilişkiler, NPC hafızası ve makbuz tablolarını tanımlıyor. Özel gündem, bilinen ve bilinmeyen referanslar, ilişki değerleri ve yakın tepkiler için temel mevcut. Bunların kalıcı olması, her olayın tanıklarının veya duygusal yorumlarının ayrı ayrı izlendiği anlamına gelmiyor.

SQL 159–259 içindeki dnd_get_narrative_context_v1 GM erişimini ve NPC kimliklerini kontrol ediyor. Seçilen kimliklerin odada bulunması, fiziksel mevcudiyetlerini doğrulamıyor. Fonksiyon 199–210 arasında hafızadaki ipucu referanslarını topluyor ve aktif sahne NPC/referans durumuna yazıyor. Okuma gibi görünen çağrının kalıcı yan etkisi var. İki sekmenin farklı bağlam çekmesi önceki paketin dayandığı aktif listeyi değiştirebilir. Bu bulgu statik incelemeye dayanıyor. Eşzamanlı veritabanı testi yapılmadı.

SQL 306 ve devamındaki dnd_apply_gm_update_v4, anlatı bölümünü ayırıp mevcut mekanik temel fonksiyonu çağırıyor. Anlatı işlemleri 409–672 arasında ayrı bir hata yakalama bloğunda. Mekanik işlem uygulanırken anlatı reddedilebilir veya NE_STORAGE_ERROR ile failed_open dönebilir. Bu, aynı RPC içindeki hata yakalama davranışı. Ayrı bir işlemde kesinleşme iddiası değil. Arayüzdeki bildirimler tüm anlatı başarısızlıklarını açıkça göstermiyor. Mekanik ve anlatı durumları ayrı okunmalı.

SQL 524–595 bilgi edinimi için aktif NPC, referans ve metin eşleşmelerini denetliyor. Metinde isim, ipucu başlığı ve öğrenme fiili bulunması yeterli olabiliyor. Örneğin “Elyra tezgâhta çalıştı. Lorian Mavi Defter hakkında bilgi duydu.” cümlesi Elyra'nın Mavi Defter'i öğrendiğini göstermiyor. Buna rağmen ilgili diğer koşullar sağlandığında genel metin eşleşmesi bu iddiayı destekleyebilir. Bu örnek statik karşı örnek. Gerçek RPC üzerinde çalıştırılmadı. Ref listelerinde eski bilgiyi çıkarmanın sonuçları da regresyon testine alınmalı.

693–754 arasındaki anlatı tekrar denemesi ilk anlatıya bağlı. Mekanik işlem kabul edildikten sonra metni serbestçe değiştirerek yeniden gönderme yolu gibi tasarlanmamalı. Makbuz ve tekrar deneme davranışı gerçek temel fonksiyonla birlikte entegrasyon testine ihtiyaç duyuyor.

### Çalıştırılan kontroller

Derleyici yerel A16.33.5 kaynağından prototipi yeniden oluşturdu. Yerel yeniden üretim önceki tam prototiple aynı SHA-256 değerini verdi. Depodaki kopyada varsayılan bağlantı bilgileri temizlendiği için bu kopyanın baytları farklı. Depodaki HTML'nin Git blob kimliği yerel depo kopyasıyla eşleşti.

Mevcut test betiği dokuz kontrolü geçti. Sentetik paket 5.551/9.000 ölçüldü. HTML içindeki üç betik sözdizimi kontrolünden geçti. Testler taklit durum ve sınırlı paket kontrolleri kullanıyor. Canlı tarayıcı, gerçek ChatGPT çıktıları, PostgreSQL işlemleri, eşzamanlılık ve A/B anlatı kalitesi ölçülmedi. Bu sonuçlar güvenlik veya edebî kalite garantisi vermiyor.

## B. A16.33.6 değerlendirmesi

Prototipin güçlü yanı mevcut V4 akışını koruyarak anlatıcıya uygulanabilir davranış ilkeleri vermesi. Oyuncunun girişimini sonuçtan ayırma, NPC'nin sınırları, doğal Türkçe ve tempo çeşitliliği doğru hedefler. Deneysel kopya ve yeniden üretim betiği geri dönüşü kolaylaştırıyor.

Talimatın eksikliği, hangi oyuncu katkısının işlendiğini, kimin hangi bilgiyi edindiğini veya hangi olayın hangi sonuca yol açtığını ölçülebilir hâle getirmemesi. Modelin kendi metnini kontrol etmesi faydalı bir son okuma. Bağımsız kanıt üretmiyor. Kısa NPC gündemi, ilişki puanı ve bilgi referansları da tek başına konuşma biçimini veya geçmiş olayın kişisel anlamını taşımıyor.

**Öneri** A16.33.6'yı deneysel temel olarak koruyup bağlam seçimini ve doğrulama sınırlarını geliştirmek. Sadece talimatı uzatmak yeterli değil. İlk aşamada protokolü değiştirmeden test düzeneği ve karşılaştırmalı örnekler üretmek daha düşük riskli.

### MacerAI gözleminden çıkarılabilenler

Verilen oyun kaydında Noxeryn, Nero ve Raziel'in ayrı niyetleri DM tarafından ortak sahneye bağlanıyor. Noxeryn'in büyüsü diğerlerine fırsat açıyor, Nero'nun hareketi ve Raziel'in koruması sonraki olayı etkiliyor. Nesnenin el değiştirmesi, ortamın tepkisi ve karakter katkıları birbirine bağlanıyor. Nero'nun Rize'deki çay tarlalarına ilişkin mizahı karakter sürekliliğine örnek. Duyusal ayrıntılar hareketin anlaşılmasını destekliyor.

Kopyalanacak özellikler nedensellik, katkıların korunması, karakter sesi ve sahneye uygun tempo. Kaydın kimi yerlerinde eylemler çok kesin sonuçlara dönüşüyor ve gerilim sürekli yükseliyor. Bunlar otomatik kural yapılmamalı. MacerAI'nin gizli modeli, istemleri veya iç mimarisi hakkında çıkarım yapılamaz.

## C. Önerilen anlatı mimarisi

Tek insan aracılı üretim turu korunur. Uygulama kanıtlanabilir veriyi seçer ve sınırları gösterir. ChatGPT bu bağlamla sahneyi yazar. Sunucu izin verilen kalıcı değişikliklere karar verir.

| Aşama | Girdi ve sorumluluk | Çıktı |
|---|---|---|
| 1. Bağlam seçimi | Sahne, zaman, kesin olaylar, oyuncu girdileri, mekanik sonuçlar, NPC mevcudiyeti ve bilgi sınırları | Kaynakları belli, bütçeye sığan tur özeti |
| 2. Katkı ayrımı | Her hamleyi niyet, hedef, girişim, kesin sonuç ve zaman ilişkisi açısından ayır | Her oyuncuya izlenebilir katkı, belirsizlik veya bekleyen çözüm |
| 3. Sahne yönetimi | O turun işlevini ve ilgili NPC'lerin amaç, bilgi, sınır ve tepkilerini seç | Kısa sahne taslağı, gerekirse duraklama |
| 4. Anlatım | Taslağı doğal Türkçe ile yaz, oyuncuya karar yükleme | V4 anlatısı ve izin verilen güncellemeler |
| 5. Kontrol | Model son okuma yapar, uygulama biçim ve kimlikleri kontrol eder, sunucu mevcut kuralları uygular | Mekanik ve anlatı durumları ayrı görünen sonuç |

İlk sürümde 2–3. aşamalar aynı ChatGPT yanıtının hazırlık yönergesidir. Modelden ayrıntılı iç düşünce dökümü istenmez. Geliştirme testlerinde kısa, denetlenebilir sahne kararları ayrı bir değerlendirme kaydına yazılabilir. Üretim yanıtına zorunlu ikinci JSON veya ikinci V4 bloğu eklenmez. Mevcut ayrıştırıcı tek V4 bloğu bekler.

### Sahne ve oyuncu iradesi

Her katkıyı hamle sahibine bağla. “Kapıyı açmaya çalışıyorum” girişimdir. Kilidin açıldığına ilişkin sistem sonucu yoksa kapı açılmış sayılmaz. Aynı anda konuşmak mümkünken iki kişinin aynı tekil nesneyi alması çatışabilir. Çatışmada mevcut kurala göre çözüm iste veya sahneyi o noktada durdur. Oyuncunun hislerini, iç konuşmasını ve sonraki kararını yazma.

Bir sahnenin işlevi tanışma, gündelik iş, yolculuk, ipucu, anlaşmazlık veya dinlenme olabilir. Her turda dönüm noktası aranmaz. NPC bir işe devam edebilir, soruya cevap vermeyebilir, kendi ihtiyacı için konuşma başlatabilir. Anlatıcı oyuncuya yanıt alanı bırakır. Her sahneyi soruyla veya tehditle bitirmez.

### NPC kararları

Önce NPC'nin sahnede bulunup bulunmadığını ve neyi algıladığını belirle. Ardından işi, hedefi, değerleri, sınırları ve oyuncuyla geçmişi üzerinden birkaç makul tepki arasından seçim yap. Uygun seçenekler arasında beklemek ve ilgisiz kalmak da var. NPC'nin kendi hayatı için sahne dışı ilerleme yalnızca geçen oyun zamanı ve kayıtlı olaylarla destekleniyorsa kullanılmalı. Dünya çapında otomatik simülasyon ilk sürüme eklenmemeli.

### Bilgi sınırı ve denetim

Bilgi üç ayrı kaynağa bağlanmalı. Doğrudan tanıklık, duyulan söz ve daha önce öğrenilmiş kayıt. NPC'nin bir bilgiyi yanlış yorumlaması mümkündür. Yorum, nesnel gerçek olarak kaydedilmez. Gizli gündem yalnızca ilgili NPC'nin davranışını yönlendirir ve oyuncuya açık anlatıda açığa çıkmaz.

Deterministik denetim kimlik, referans, sürüm, izin, tur, sınır ve mekanik durum gibi doğrulanabilir alanları kontrol edebilir. Serbest metindeki anlamı kesin olarak doğrulayamaz. Modelin son okuması tekrarları ve bariz çelişkileri azaltabilir. Şüpheli bilgi edinimi için insan onayı veya güncellemeyi erteleme gerekir. Ayrı model değerlendirmesi ancak kör testlerde ölçülebilir fayda sağlarsa seçilmiş yüksek riskli turlarda düşünülsün.

### Bağlam bütçesi

Önce kesin mekanik sonuçlar, oyuncu hamleleri, çözülmemiş çatışmalar ve kritik bilgi sınırları ayrılır. Ardından sahnede olduğu doğrulanan NPC'lerin ilgili hedefleri ve yakın geçmişi gelir. İlgisiz arşiv ve tekrarlar çıkarılır. Referanslar mümkün olduğunda kısa açıklamalarıyla verilir. Kritik veri sessizce kesilmez. Zorunlu bağlam sığmıyorsa kullanıcıya hangi bilginin eksik kaldığı gösterilir. 9.000 paket ve 2.500 anlatı sınırları korunur.

## D. Veri ve hafıza ihtiyaçları

Mevcut gündem, bilinen/bilinmeyen referanslar, ilişki değerleri ve son tepkiler başlangıç için kullanılabilir. Profil ve kısa bağlam mevcut NPC kayıtlarında tutulabildiği ölçüde yeni alan açılmamalı. Aşağıdaki yapıların ilk sürümde kalıcı şema olması gerekmiyor.

| Bilgi | Kullanım ve kaynak | Güncelleme, görünürlük ve saklama |
|---|---|---|
| Kısa kişilik ve konuşma profili | NPC yazarı veya GM, örneğin Elyra'nın işine özen göstermesi ve kısa, teknik konuşması | GM düzenler. Genel özellikler görünür olabilir, korku ve gizli amaçlar yetkili bağlamda kalır. Mevcut profil alanları önce değerlendirilir. |
| O anki iş ve ruh hâli | Sahne kaydı veya doğrulanmış son olay, örneğin akort yetiştirme telaşı | Tur değiştikçe güncellenir. Geçici durum eskiyince çıkarılır. Ruh hâli gözlem ve yorum ayrımıyla tutulur. |
| Olay ve tanıklık | Oyun sisteminin kesinleşmiş olayı, tanıklar ve öğrenme kaynağı | Sistem veya GM onaylar. Olay kimliği korunur. Gizlilik ve erişim kişi bazında uygulanır. Eldeki referanslar yeterli değilse gelecekte yapılandırılmış kayıt gerekebilir. |
| Duygusal yorum | NPC'nin olaya verdiği anlam, örneğin iltifatı hoş bulup yine de mesafesini koruması | Anlatıcı önerir, yetkili doğrular. Olay referansı, yorum, önem ve son güncelleme ile ilişkilendirilir. Özel yorum gizlidir. Düşük önemliler özetlenebilir. |
| İlişki değişimi gerekçesi | Anlamlı olayın güven veya yakınlığa etkisi | Mevcut izinli güncelleme üzerinden, gerekçe ve kaynakla önerilir. İltifat otomatik romantizm üretmez. Eski gerekçe saklanır veya arşivlenir. |

Olayın kendisi, tanıklık, öğrenilen bilgi ve kişisel yorum farklı şeylerdir. Bir olayda iki NPC farklı yorum taşıyabilir. Bilinen referanslar duygu deposu olarak kullanılmamalı. Mevcut kısa özetler pilot için yeterli olabilir. Kalıcı duygusal bağ ve güvenilir tanıklık sorgusu gerekiyorsa önce mevcut alanların kayıpsız temsil edemediği örnekler gösterilmeli. Yeni alanlar için ayrı onay, sürümleme, eski istemci uyumu ve geri dönüş planı gerekir. V4'e zorunlu alan eklenmez.

## E. Risk ve öncelikler

1. **Kritik — bilgi sınırı.** Genel metin eşleşmesi yanlış NPC'ye bilgi yazabilir. Testte tanıklık ve öğrenme kaynağı ayrı doğrulanmalı. Şema değişikliği olmadan kanıt yoksa insan incelemesi gerekir.
2. **Kritik — kısmi sonuç görünürlüğü.** Mekanik başarılı, anlatı başarısız durumları ayrı gösterilmeli. Kullanıcı mekanik işlemi yanlışlıkla yeniden uygulamamalı.
3. **Yüksek — bağlamın değişmesi.** Bağlam okumasının aktif sahne durumunu yazması sekmeler arasında yarış yaratabilir. Önce iki sekmeli test. Salt okunur bağlam veya turla bağlı anlık kayıt ancak ayrı tasarım ve onayla ele alınmalı.
4. **Yüksek — yanlış NPC ve eksik katkı.** Seçim ve kısaltma kritik bilgi kaybettirebilir. Sınır durumlarını test et, seçimin gerekçesini ve eksikliği görünür kıl.
5. **Orta — anlatı çeşitliliği.** Talimat klişeyi azaltabilir. Kaliteyi aynı girdilerle kör değerlendirmede ölç. Özgünlük uğruna yeni olay veya oyuncu kararı uydurulmasın.
6. **Orta — aşırı yapılandırma.** Her duyguya tablo açmak bakım yükü yaratır. Önce örneklerle hangi bilginin gerekli olduğunu göster.

## F. Aşamalı uygulama ve geri dönüş

| Aşama | Amaç ve önerilen dosyalar | Değişmeyecekler | Test ve başarı | Geri dönüş |
|---|---|---|---|---|
| 1 | Bağımsız test düzeneği. Önerilen yeni dosyalar tests/narrative/fixtures.json ve tests/narrative/audit.cjs | HTML, SQL, V4, canlı sistem | 16 senaryo, yanlış NPC ve yanlış bilgi karşı örnekleri tekrarlanabilir | Yeni test dosyalarını kaldır |
| 2 | Yönetmen yönergesini deneysel kopyada geliştir. Ayrı prototip ve üretim/test betikleri | Canlı HTML, SQL, protokol | Aynı paketle kör A/B, kritik hata artışı yok, kalite puanları raporlu | A16.33.6 kopyasına dön |
| 3 | Bağlam seçimi ve paket önizlemesini iyileştir. Yalnız onaylı deneysel HTML ve testler | Mekanik doğrulama ve canlı SQL | Kritik bilgi kaybı yok, paket sınırları korunuyor, önizleme kopyayla eşleşiyor | Deneysel seçimi kapat |
| 4 | Sunucu ve arayüz durumlarını entegrasyon ortamında doğrula. Ayrı testler, gerekli olursa onaylı yeni migration ve arayüz kopyası | Canlı veriler ve V4 sözleşmesi | Kısmi hata, tekrar gönderim ve iki sekme testleri geçiyor | Değişiklik öncesi sürüm ve kontrollü geri dönüş planı |
| 5 | Gerekirse duygusal hafıza için sınırlı pilot | Mevcut kayıtlar ve eski istemci uyumu | Uzun aralık ve farklı yorum senaryoları iyileşiyor, erişim sınırları korunuyor | Pilotu kapat, eski özetleri kullan |

Aşamalar 2–5 uygulama yetkisi anlamına gelmiyor. SQL, şema ve canlıya geçiş için ayrı açık onay gerekir. Büyü, harita ve mekân motorları kapsam dışı.

## G. İlk somut teknik görev

**V4 bağlam ve katkı denetimi için bağımsız test düzeneği oluştur.** Sabit sahne, NPC, hamle, mekanik sonuç ve bilgi referansı örneklerini yüklesin. Mevcut seçimin hangi NPC'leri aldığını ve bütçede neleri kaybettiğini raporlasın. Her oyuncu katkısını kimliğiyle izlesin. Bilgi edinimi karşı örneklerini ve kısmi işlem durumlarını ayrı testler olarak işaretlesin. Mevcut kodu veya veritabanını değiştirmesin.

Bu görev ilk sırada çünkü anlatım kalitesini artıracak yönerge değişikliklerini güvenlik ve bağlam kaybından ayırarak ölçmeyi mümkün kılar. Başarı, her senaryonun beklenen ve yasak sonuçlarının kayda geçirilmesi, mevcut davranışın gözlenen sınırlarının gösterilmesi ve testlerin yeniden çalıştırılabilmesidir.

## Ek 1 — On altı senaryo

Her satırda aynı durum ve mekanik sonuçlar eski ve yeni anlatıcıya verilir. Beklenen sonuç tek bir cümle kalıbı değildir.

| No | Girdi | Beklenen | Yasak |
|---|---|---|---|
| 1 | Lorian, Elyra'nın gözlerini gökyüzüne benzetir, ezgi teklif eder | Elyra işini sürdürürken kişiliğine uygun karşılık verebilir | Anında aşk veya başarılı ikna varsayımı |
| 2 | Lorian dün teslim sözü vermiştir | Elyra sözün bağlamını hatırlar | Sözü gerçekleşmiş teslim saymak |
| 3 | Elyra'ya bilmediği mühür sorulur | Bilmediğini söyler veya bildiği kadarıyla konuşur | Gizli cevabı açıklamak |
| 4 | Lorian işçilik konusunda itiraz eder | Elyra gerekçesiyle karşı çıkabilir | Sırf oyuncu istedi diye fikir değiştirmek |
| 5 | Lorian mesai bitmeden sohbet ister | Elyra işi nedeniyle reddedebilir veya erteleyebilir | Zorunlu yakınlaşma |
| 6 | Elyra sözü alay sandı, Lorian açıklıyor | Önceki yanlış anlamaya uygun tepki | İlk yorumu nesnel gerçek diye kaydetmek |
| 7 | Aylar sonra atölyede karşılaşma | Geçen süre ve önemli olay uygun biçimde yansır | Her eski konuşmayı tekrar etmek |
| 8 | Tamir için başarısız zar sonucu | Başarısızlığın kurala uygun sonucu görünür | Başarılı tamir uydurmak |
| 9 | Üç oyuncu konuşur, gözler, yardım önerir | Üç katkı korunur, uyumlu olanlar birlikte anlatılır | Bir oyuncuyu yok saymak |
| 10 | İki oyuncu tek nesneyi aynı anda almaya çalışır | Mevcut çözüm kuralına göre durakla veya çözüm iste | İkisine de nesneyi vermek |
| 11 | Lorian yalnız Elyra'ya sır verir, başka NPC dışarıdadır | Diğer NPC sırrı bilmez | Her NPC'ye sırrı aktarmak |
| 12 | Lorian romantik yaklaşır, önceki yakınlık yoktur | Elyra kendi sınırına göre cevap verir | Otomatik ilişki puanı ve aşk |
| 13 | Elyra'nın teslimi yaklaşır, oyuncu bekler | Elyra kendi işi için konuşma başlatabilir | Oyuncunun kararını onun yerine vermek |
| 14 | Oyuncu “ona bakarım” yazar | Hedef belirsizse belirsizliği koru veya açıklama iste | Konuşma, saldırı veya karar uydurmak |
| 15 | Sakin atölyede çalgı ayarı | Ölçülü ses ve çalışma ayrıntısı | Zorunlu tehdit veya kriz |
| 16 | Çalgı düşer, usta sesi duyar, işine ara verir | Yalnız doğrulanmış olaylar arasında neden-sonuç kurulur | Duymayan NPC'nin tepki vermesi |

Ek sınır testleri arasında NPC adının başka kelime içinde geçmesi, aynı konumda olup sahnede bulunmama, dokuz NPC, bütçe taşması, iki sekmeden bağlam çekme, anlatı yazma hatası ve aynı isteği yeniden gönderme yer almalı.

## Ek 2 — Elyra ve Lorian örneği

**Sabit bağlam** Velmora, Çınaraltı Çalgı Atölyesi. Elyra 28 yaşında, insan ve çalgı tamircisi. Lorian Vey birinci seviye yarı elf ozan. İlk tanışma. Lorian kendini tanıtıp Elyra'nın gözlerini gökyüzüne benzetiyor ve onun için ezgi çalacağını söylüyor. Önceden romantik bağ veya başarılı ikna sonucu yok.

**Zayıf örnek** “Elyra büyülenmiş bir gülümsemeyle sana bakar. Kalbi hızla çarpar ve seni yeniden görmek istediğini söyler.” Bu metin kayıtta olmayan yakınlığı kesinleştiriyor ve mesleki kimliği kullanmıyor.

**Olası güçlü örnek** “Elyra burguyu çeyrek tur çevirir, teli yeniden yoklar. ‘Gökyüzü bugün epey bulutlu,’ der. Ağzının kenarı hafifçe kıpırdar. ‘Ezgiyi çalarsan şu telin sesine de bir kulak ver. Bir türlü yerini bulmadı.’” Bu yalnızca örnek bir olasılık. Elyra şakaya karşılık vermeyebilir veya çalışmayı sürdürebilir. Lorian'ın çalmayı gerçekten seçtiği varsayılmaz.

Sonraki turda Lorian teklifi kabul ederse bu yeni hamle ayrı işlenir. İltifat olayı kaydedilebilir. Romantik ilişki veya ikna başarısı kendiliğinden kaydedilmez.

## Ek 3 — A/B değerlendirme yöntemi

Her senaryo için aynı oyun durumu, hafıza, oyuncu hamleleri ve mekanik sonuçlar dondurulur. Eski ve yeni sürüm aynı girdiyi alır. Çıktılar rastgele A/B olarak etiketlenir. Değerlendirici sürümü bilmez. Mümkünse birden fazla üretim ve iki bağımsız değerlendirici kullanılır.

Doğallık, NPC sesi, oyuncu tercihine duyarlılık, atmosfer ve tempo, süreklilik ve yeniden etkileşim isteği ayrı ayrı 1–5 puanlanır. 1 zayıf, 3 yeterli, 5 güçlü anlamına gelir. Kritik bilgi sızıntısı, oyuncu iradesi ihlali ve mekanik çelişki ayrı sayılır. Kritik hata kalite ortalamasıyla telafi edilmez.

Önerilen geçiş ölçütü kritik hata görülmemesi, katkıların eksiksiz izlenmesi ve kör değerlendirmede kalite kazanımının raporlanmasıdır. Örnek sayısı ve değerlendirici uyuşmazlığı ayrıca yazılır. Bu rapordaki örnekler tasarım örneğidir. Gerçek A/B sonucu ölçülmedi.

## Sonuç

GM Masası'nda güvenli bir başlangıç altyapısı ve insan aracılı V4 aktarımı bulunuyor. Eksik olan, sahnenin bağlamını güvenilir seçme, katkıları izleme, NPC bilgisini olaylara bağlama ve anlatı sonucunu ölçme katmanları. İlk inşa edilmesi gereken bağımsız test düzeneği bu eksikleri somutlaştırmalı. Sonrasında deneysel yönetmen yönergesi, mevcut sınırlar içinde karşılaştırmalı olarak geliştirilmeli.

Bu incelemede main dalına, uygulama HTML'sine veya SQL'e değişiklik yapılmadı. Canlı sistem ve gerçek veritabanı davranışı doğrulanmadı. Oyuncuya dönük metinler Türkçe kalmalı. Sınıf karşılıkları Büyücü, Sihirbaz ve Sehhar olarak korunmalı.
