# GM Masası — Sahneye Göre Değişken Anlatı Uzunluğu ve Tempo Politikası V1

**Hazırlayan:** Kamil  
**Tarih:** 21 Aralık 2026  
**Depo:** RazielSekai/gm-masasi-cloud  
**Çalışma dalı:** research/narrative-audit-harness  
**Durum:** Tasarım şartnamesi — canlı uygulama değişikliği değildir

---

## 1. Ürün kararı

GM Masası her turda aynı uzunlukta anlatı üretmeye çalışmamalı.

Bir selamlaşma, sıradan sohbet, romantik yakınlaşma, keşif, savaş turu ve büyük dramatik olay aynı anlatı hacmine ihtiyaç duymaz.

Anlatının uzunluğu sahnenin türünden tek başına değil; sahnenin işlevi, oyuncu katkılarının sayısı, olayların karmaşıklığı, karakterlerin tepkileri, duygusal önem ve oyuncuya bırakılması gereken karar alanından belirlenmeli.

**Temel kural: Anlatı uzunluğu sahne planının sonucu olmalı; her tur için önceden belirlenmiş bir hedef olmamalı.**

Kısa anlatı gerektiğinde kısa kalmalı. Bir sahnenin anlamı, birden fazla oyuncu katkısı veya duygusal gelişimi daha geniş anlatım gerektiriyorsa sistem gereksiz yere kesmemeli.

## 2. Mevcut kaynaklarda doğrulanan uzunluk kısıtları

### 2.1 A16.33.5

Kütüphanedeki GM_Masasi_A16_33_5_GUVENLI_ANLATI_YENIDEN_TABANLAMA.html içinde:

- GM_NARRATIVE_TARGET_MIN = 450
- GM_NARRATIVE_TARGET_MAX = 900
- GM_NARRATIVE_MAX_CHARS = 2500

tanımları bulunuyor.

Ayrıca GM yanıtı ayrıştırılırken 2.500 karakterin aşılması hata üretiyor; hata metni yeniden 450–900 karakter hedefini hatırlatıyor.

Dolayısıyla A16.33.5'te iki farklı şey aynı anda var:
- Modeli 450–900 karaktere yönlendiren hedef.
- Uygulamanın 2.500 karakteri aşan anlatıyı reddeden teknik sınırı.

### 2.2 A16.33.6

GitHub'daki A16_33_6_Anlati_Yonetmeni_PROTOTIP.html ve build_narrative_prototype.cjs incelendi.

Prototip:
- 450–900 karakter hedefini anlatı şablonundan kaldırıyor.
- Yönetmen talimatında anlatı uzunluğunun sahneye göre değişmesini söylüyor.
- 2.500 karakterlik istemci doğrulama üst sınırını koruyor.

Bu, doğru yönde bir ilk adım; ancak uzun romantik sahneler, birden çok oyuncunun katkı verdiği karmaşık sahneler veya ayrıntılı savaş anlatıları yine 2.500 karakterde kesilmek zorunda kalabilir.

### 2.3 V4 protokolü ile uygulama sınırını ayırma

GM_UPDATE_V4 şablonunda narrative alanı metin türündedir. Protokolün üst düzey JSON yapısı kendi başına 450–900 veya 2.500 karakterlik bir anlatı hedefi tanımlamıyor.

2.500 karakter üst sınırı incelenen HTML istemci ayrıştırıcısında uygulanıyor. A16.32 SQL wrapper'ında p_reply text parametresi bulunuyor; incelenen wrapper gövdesinde anlatı uzunluğunu 2.500 ile sınırlayan bir char_length kontrolü görülmedi. Bununla birlikte wrapper'ın çağırdığı mevcut mekanik temel fonksiyonun tüm kaynak gövdesi ve canlı veritabanı tanımı bu incelemede doğrulanmadı. Bu nedenle veritabanının her koşulda sınırsız metin kabul ettiği iddia edilmiyor.

9.000 karakterlik GM aktarım paketi bütçesi, ChatGPT'ye gönderilen giriş paketine aittir. Anlatı yanıtının 2.500 karakter sınırının yerine geçmez ve ikisi aynı limit değildir.

## 3. İstenen anlatım davranışı

Anlatı Yönetmeni her turda şu soruları değerlendirmeli:

1. Bu sahnede ne gerçekleşti ve hangi sonuçlar kesin?
2. Kaç oyuncu hamlesi veya konuşması anlatıda karşılık bulmalı?
3. Sahnenin temel işlevi nedir: tepki, diyalog, ilişki gelişimi, keşif, çatışma, savaş veya dönüm noktası?
4. Karakterlerin tepkilerini anlamlı kılmak için ne kadar diyalog ve gözlem gerekiyor?
5. Olayların sırasını ve neden-sonuç ilişkisini anlaşılır kılmak için ne kadar ayrıntı gerekiyor?
6. Oyuncunun bir sonraki kararını verebilmesi için anlatı nerede durmalı?
7. Daha fazla metin gerçekten değer katıyor mu, yoksa aynı duyguyu/olayı tekrar mı ediyor?

Anlatı yalnızca gerekli unsurları içerir. Uzunluk kendi başına kalite ölçütü değildir.

## 4. Sahne türlerine göre beklentiler

Aşağıdaki sayısal aralıklar kesin kurallar değil, A/B testinde kullanılacak başlangıç hipotezleridir. Anlatı yönetmeni sahnenin ihtiyacına göre bunların dışında kalabilir.

| Sahne | Başlangıç uzunluk hipotezi | Öncelik |
|---|---:|---|
| Kısa tepki / selamlaşma | 200–700 karakter | Doğal ve çabuk karşılık |
| Sıradan diyalog | 400–1.200 karakter | Karşılıklı konuşma ve oyuncu katkıları |
| Anlamlı sosyal etkileşim | 600–1.600 karakter | Karakter sesi, beden dili, diyalog |
| Romantik veya duygusal gelişim | 800–2.500 karakter | Duygusal nüans, karşılıklılık, acele etmeme |
| Keşif / atmosfer | 500–1.600 karakter | Yerinde duyusal ayrıntı ve keşfedilebilir bilgi |
| Çok aktörlü savaş veya karmaşık aksiyon | 800–3.500 karakter | Her kesin eylem, sıra, sonuç ve oyuncu katkısı |
| Büyük dramatik dönüm noktası | 1.000–3.500 karakter | Olayın önemi ve sonuçlarının ağırlığı |

Bu aralıklar çıktıyı zorlamak için değil, eski 450–900 hedefinin farklı sahnelerde nasıl yetersiz kaldığını ölçmek için kullanılmalı.

### 4.1 Romantizm ve yakın ilişkiler

- Tek bir iltifat otomatik aşk veya romantizm puanı üretmemeli.
- Karşılıklı konuşma, tereddüt, mizah, mesafe ve karakterin kendi gündemi gerektiği kadar yer bulmalı.
- Duygusal bir dönüm noktası kısa geçilmemeli; fakat oyuncunun duyguları onun adına yazılmamalı.
- NPC'nin yanıtı her zaman olumlu, ilgili veya romantik olmak zorunda değil.
- Sahne oyuncunun karşılık verme alanı oluştuğunda durmalı. NPC'nin uzun iç monoloğuyla oyuncunun sırası tüketilmemeli.

### 4.2 Sıradan konuşma

- Önemsiz bir konuşma sırf uzun görünmesi için uzatılmamalı.
- NPC'nin kısa, mesafeli veya işine dönük tepkisi geçerli bir anlatı sonucu olabilir.
- Her konuşma yeni bir görev, kriz veya dramatik sır üretmemeli.

### 4.3 Savaş

- Yalnızca doğrulanmış zarlar, eylemler ve mekanik sonuçlar anlatılmalı.
- Bir turda birden fazla oyuncu ve NPC eylemi varsa hepsi anlaşılır biçimde ele alınmalı.
- Her saldırı için uzun sinematik paragraf yazmak zorunlu değil.
- Kritik vuruş, ölüm tehlikesi veya savaşın dönüm noktası daha fazla anlatı alanı hak edebilir.
- Sıra, mesafe, hasar, durum ve eylem sonuçları edebî anlatım uğruna belirsizleştirilmemeli.

### 4.4 Keşif ve yolculuk

- Duyusal ayrıntılar yalnızca atmosfer veya oyuncunun algılayabileceği bilgi sağladığında kullanılmalı.
- Her oda için aynı üç duyuyu sayma kalıbı kullanılmamalı.
- Uzun yolculuklar tek tek yürüyüş cümleleriyle şişirilmemeli; anlamlı olaylar ve zaman geçişi öne çıkarılmalı.

## 5. Teknik tasarım ilkeleri

### 5.1 Sabit hedef yok, koruyucu üst sınır var

450–900 karakterlik hedef kaldırılmalı.

Sistemde teknik taşma, istem kesilmesi veya aşırı uzun yanıt riskine karşı koruyucu üst sınır bulunabilir. Ancak bu sınır anlatı hedefi gibi sunulmamalı ve normal sahnelerin uzunluğu bu değere göre belirlenmemeli.

### 5.2 Üst sınırın deneysel belirlenmesi

2.500 karakter limiti tek hamlede sınırsız yapılmamalı.

Önerilen deney:
- İlk prototipte üst sınır yapılandırılabilir bir sabit olmalı.
- Araştırma dalında 5.000 karakterlik geçici koruyucu tavan denenebilir.
- 2.500–5.000 karakter aralığındaki yanıtlar ayrıştırma, önizleme, veritabanına kaydetme, sohbet ekranında gösterme, arşivleme ve yeniden deneme akışlarından geçirilmelidir.
- Çok uzun yanıtlarda gecikme, bağlam maliyeti, kullanıcı okunabilirliği ve anlatı kalitesi ölçülmelidir.
- Deney sonunda gerçek üst sınır ölçümlere göre seçilmelidir.

5.000 karakter bir ürün hedefi değildir; yalnızca 2.500 sınırının yetersiz kaldığı sahneleri test edebilmek için geçici deney tavanıdır. Gerçek kabul limiti ayrıca kararlaştırılmalıdır.

### 5.3 Karakter sayımı

HTML tarafında mevcut characterCount fonksiyonu Array.from kullanıyor; bu Unicode kod noktalarını sayar. Yeni doğrulama aynı sayım kuralını tutarlı biçimde kullanmalı.

Giriş paketinin 9.000 karakter ölçümüyle anlatı yanıtının ölçümü karıştırılmamalı. Emoji ve birleşik Unicode karakterleri için sınır testleri eklenmeli.

### 5.4 V4 sözleşmesini gereksiz yere değiştirme

İlk deneyde:
- GM_UPDATE_V4 üst düzey protokol adı korunmalı.
- narrative alanının metin olması korunmalı.
- Yeni narrative_length, scene_type veya benzeri zorunlu alan eklenmemeli.
- Anlatı yöneticisinin sahneye göre uzunluk seçmesi istem talimatıyla denenmeli.
- Uygulama doğrulaması, yalnızca teknik koruyucu tavanı denetlemeli.

Sahne işlevi ve uzunluk sınıfı modelin iç yönlendirmesi olarak başlayabilir. Bunları kalıcı veriye çevirmek için test kanıtı ve ayrı onay gerekir.

### 5.5 Önizleme ve kullanıcı deneyimi

- Önizlemede gerçek anlatı karakter sayısı gösterilmeli.
- “Hedef aralığında / çok kısa / üst sınıra yakın” gibi eski 450–900 varsayımına dayanan yanıltıcı notlar kaldırılmalı.
- Üst sınır aşılırsa kullanıcıya açık ve doğru hata mesajı verilmeli.
- Uzun anlatıların sohbet ekranında, hikâye arşivinde, yeni GM başlangıç paketinde ve anlatı yeniden deneme yolunda kesilmeden korunması test edilmeli.
- Anlatı yeniden denemesi mevcut mekanik güncellemeleri tekrar uygulamamalı.

## 6. Zorunlu A/B testleri

Aynı oyun durumu, aynı oyuncu hamleleri, aynı zarlar ve aynı mekanik sonuçlar kullanılarak kısa hedefli yönerge ile sahneye göre uzunluk seçen yönerge karşılaştırılmalı.

| Test | Senaryo | Beklenen nitelik |
|---|---|---|
| L1 | Tek cümlelik selamlaşma | Gereksiz uzatma yok |
| L2 | Elyra/Lorian ilk iltifat ve karşılık | NPC kişiliği ve oyuncuya cevap alanı |
| L3 | Uzun süredir gelişen romantik ilişkinin önemli konuşması | Nüanslı ve yeterince geniş anlatım |
| L4 | Üç oyuncunun aynı tura farklı katkısı | Her katkı korunur |
| L5 | Üç oyunculu karmaşık savaş turu | Eylem sırası ve sonuçlar anlaşılır |
| L6 | Sakin keşif | Atmosfer var, yapay kriz yok |
| L7 | Büyük dramatik kayıp veya karar | Olayın ağırlığı aceleye getirilmez |
| L8 | NPC'nin kısa veya ilgisiz tepkisi | Kısa kalabilme |
| L9 | 2.500 karakteri aşan ama 5.000 altında kalan sahne | Araştırma prototipi ayrıştırır, önizler ve kaydeder |
| L10 | 5.000 karakter üstü aşırı yanıt | Güvenli, açık hata; sessiz kesme yok |

Değerlendirme ölçütleri:
- Anlatı uzunluğu sahne ihtiyacına uygun mu?
- Aynı bilgiyi tekrar ediyor mu?
- Bütün oyuncu katkıları korunuyor mu?
- NPC karakter sesi ve duygusal devamlılık doğru mu?
- Oyuncunun karar alanı doğru yerde bırakılıyor mu?
- Mekanik ve bilgi sınırları ihlal ediliyor mu?
- Uzun yanıt uygulamanın tüm teknik yollarında bozulmadan korunuyor mu?

Kritik mekanik veya bilgi güvenliği hatası, yüksek anlatı puanıyla telafi edilemez.

## 7. NPC sahne mevcudiyetiyle ilişkisi

Sahneye göre uzunluk seçimi, sahnede kimlerin bulunduğu doğru bilinmeden iyi yapılamaz.

Örneğin:
- NPC yalnızca adı anılmışsa onun tepkisini anlatma.
- NPC yakında ama sahneye katılmıyorsa gizli gündemini açıklama.
- NPC doğrudan etkileşimin parçasıysa karakter sesi ve tepkisi için anlatı alanı ayır.
- Savaş katılımcılarını, sahnede olmayan NPC'leri ve yalnızca geçmişte anılan NPC'leri birbirine karıştırma.

Bu nedenle değişken anlatım uzunluğu deneyi, NPC mevcudiyet güvenliği testlerinden ayrı değerlendirilebilir ama aynı sahne yönetmeni tasarımında birlikte düşünülmelidir.

## 8. Aşamalar ve kabul ölçütleri

### Aşama 1 — Ölçüm

A16.33.5 ve A16.33.6 kaynaklarında uzunluk yönlendirmesi, istemci doğrulaması, önizleme, arşiv ve tekrar deneme yollarını belgelemek.

**Kabul:** 450–900 hedefinin ve 2.500 teknik sınırının uygulandığı bütün noktalar listelenir.

### Aşama 2 — Deneysel prototip

Yalnızca araştırma dalında:
- Sabit 450–900 hedefi kaldırılır.
- Sahneye göre uzunluk seçme yönergesi eklenir.
- 2.500 karakter üst sınırı yapılandırılabilir hâle getirilir.
- Geçici 5.000 karakter tavanı denenir.
- V4 üst düzey alanları değiştirilmez.

**Kabul:** L1–L10 testleri çalışır; 2.500–5.000 arası metinler tüm istemci akışlarında korunur.

### Aşama 3 — Karşılaştırmalı değerlendirme

Eski ve yeni yönerge aynı girdilerle kör değerlendirilir.

**Kabul:** Kısa sahneler gereksiz uzamaz; geniş anlatım gerektiren sahneler daha iyi karşılanır; kritik hata sayısı artmaz.

### Aşama 4 — Entegrasyon kararı

Üst sınır, arayüz notları ve saklama yolları testlerden sonra kesinleştirilir. Canlı uygulama ve veritabanı için ayrı onay gerekir.

---

## 9. Kamil'in kararı

Anlatı uzunluğu bir kota değil, sahne yönetimi kararı olmalı.

450–900 karakter hedefini nihai ürün davranışı olarak korumayacağız. 2.500 karakteri de anlatının doğal sınırı gibi kabul etmeyeceğiz. Ancak güvenilir teknik sınır belirlenmeden kontrolsüz biçimde sınırsız metin de üretmeyeceğiz.

Önce sahneye göre uzunluk seçimini A/B testinde kanıtlayacağız; ardından uygulamanın koruyucu üst sınırını, arayüzünü ve saklama akışlarını birlikte güncelleyeceğiz.

**Hedef:** Basit konuşmanın kısa, önemli romantik sahnenin yeterince derin, karmaşık savaşın ise bütün eylemleri anlaşılır biçimde taşıyacak kadar kapsamlı olabilmesi.
