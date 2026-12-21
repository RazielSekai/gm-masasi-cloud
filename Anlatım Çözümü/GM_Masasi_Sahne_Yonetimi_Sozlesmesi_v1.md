# GM Masası — Sahne Yönetimi Sözleşmesi V1

**Hazırlayan:** Kamil  
**Tarih:** 21 Aralık 2026  
**Depo:** RazielSekai/gm-masasi-cloud  
**Çalışma dalı:** research/narrative-audit-harness  
**Durum:** Tasarım sözleşmesi — uygulama, canlı veritabanı veya oyuncu verisi değişikliği değildir  
**İlişkili belgeler:**
- \`GM_Masasi_NPC_Sahne_Mevcudiyeti_ve_Bilgi_Guvenligi_Tasarim_v1.md\`
- \`GM_Masasi_Anlati_Uzunlugu_ve_Sahne_Temposu_Politikasi_v1.md\`

---

## 1. Amaç

Bu sözleşme, Anlatı Yönetmeni'nin her oyuncu turundan önce dünyayı ve o anki sahneyi nasıl anlaması gerektiğini tanımlar.

Anlatı Yönetmeni yalnızca iyi cümleler kuran bir metin üreticisi değildir. Önce mevcut oyun durumunu doğru okumalı, sonra sahnenin sınırlarını ve katılımcılarını belirlemeli, karakterlerin neyi bilebileceğini değerlendirmeli, oyuncu eylemlerinin ne ölçüde sonuçlandığını ayırt etmeli ve ancak bundan sonra anlatıyı üretmelidir.

Bu sözleşmenin hedefi aşağıdaki beş soruya güvenilir cevap üretebilmektir:

1. **Neredeyiz ve hangi sahnedeyiz?** Sahnenin kimliği, sürekliliği ve geçişleri nedir?
2. **Kim gerçekten burada?** Kim sahnede, kim yakında, kim yalnızca anıldı ve kim için bilgi yok?
3. **Kim ne biliyor?** Bir NPC hangi olayı hangi kanaldan öğrenmiş olabilir?
4. **Bu sahnenin işi ne?** Konuşma, romantik gelişim, keşif, soruşturma, savaş veya başka bir işlev mi önde?
5. **Bu sahne nasıl anlatılmalı?** Ne kadar ayrıntı, hangi tempo ve ne kadar oyuncu karar alanı gerekiyor?

**Ana ilke:** Anlatı Yönetmeni önce sahne durumunu anlamlandırır, sonra anlatır. Eksik kanıtı hayal gücüyle doldurmaz.

## 2. Kapsam ve değişmez sınırlar

Bu sözleşme anlatı kararlarının tasarımını kapsar. Tek başına yeni bir oyun kuralı, veritabanı şeması veya V4 protokolü değildir.

### 2.1 Korunacak mevcut altyapı

İlk uygulama denemesinde aşağıdakiler korunur:

- \`GM_UPDATE_V4\` kök sözleşmesi ve mevcut aktarım/yanıt akışı.
- V4 içindeki \`ne.v=2\` anlatı güncelleme alanı ve mevcut \`state_updates.npc_knowledge_updates\` yapısı.
- Mekanik değişikliklerin sunucu tarafında doğrulanması ve uygulanması.
- Makbuz/idempotency ve tekrar deneme davranışı.
- Oyuncu başına eylem ayrımı ve çok oyunculu tur bütünlüğü.
- Eski sohbet arşivi ile sıkıştırılmış GM hafızası ayrımı.
- Oyuncu zarları ve GM/NPC zarları arasındaki mevcut sorumluluk ayrımı.

Bu sözleşme ilk aşamada yeni V4 kök alanı, yeni SQL tablosu, yeni RPC veya canlı şema değişikliği istemez. İleride böyle bir gereksinim doğarsa, önce testle kanıtlanır ve ayrı değişiklik olarak değerlendirilir.

### 2.2 Anlatıcının değiştiremeyeceği gerçekler

Anlatı metni tek başına aşağıdaki sonuçları doğuramaz:

- HP, geçici HP, seviye, XP, para veya eşya değişikliği;
- büyü öğrenme, büyü yuvası veya sınıf özelliği kazanımı;
- görev, ipucu, konum veya envanter kaydının mekanik olarak eklenmesi;
- zar sonucu, saldırı isabeti, hasar, kurtarma atışı veya durum etkisi;
- oyuncu karakterinin seçimi, iç düşüncesi, duygusu veya gelecekteki eylemi.

Bunlar ancak mevcut mekanik/sunucu kuralları ve doğrulanmış yapılandırılmış güncellemeler üzerinden gerçekleşir.

### 2.3 Normatif ifadeler

Bu belgede:

- **MUST / ZORUNLU:** Uygulama veya anlatı akışı bu kurala uymalıdır.
- **MUST NOT / YASAK:** Bu davranışa izin verilmez.
- **SHOULD / ÖNERİLEN:** Güçlü varsayılandır; istisna gerekçelendirilmelidir.
- **MAY / İSTEĞE BAĞLI:** Sahnenin ihtiyacına göre kullanılabilir.

## 3. Sahne modeli: konum metni değil, sürekliliği olan olay alanı

### 3.1 Sahne tanımı

Bir sahne; belirli bir zaman ve bağlam içinde, katılımcıların birbirlerini etkileyebildiği, algı ve eylem sınırları bulunan anlatı alanıdır.

Sahne yalnızca \`memory.scene\` metninden ibaret değildir. Serbest metin sahneyi tarif edebilir ama tek başına sahnenin kimliğini, katılımcı listesini veya bilgi edinme kanıtını belirleyemez.

Sahne modelinin kavramsal bileşenleri:

| Bileşen | Anlamı |
|---|---|
| Sahne kimliği | Aynı olay alanının devam edip etmediğini ayırt eden kimlik |
| Sahne revizyonu | Aynı sahne içinde katılımcı/olay durumunun hangi sürümde olduğunu belirten sıra |
| Yer | Harita/atlas konumu veya doğrulanmış metinsel yer referansı |
| Zaman | Oyun içi zaman ve gerektiğinde zaman aralığı |
| Amaç | Sahnenin birincil anlatı işlevi |
| Katılımcılar | Oyuncular ve kanıtlı NPC katılımcıları |
| Olay izi | Sahneyi başlatan, değiştiren veya bitiren doğrulanabilir olaylar |
| Süreklilik notu | Sahneye ait kısa, tarafsız durum özeti |

Bu tablo bir V4 JSON şeması önerisi değildir. İlk aşamada bunlar, üretim öncesi geçici \`SceneContext\` değerlendirmesinin kavramsal girdileridir.

### 3.2 Sahne kimliği ve süreklilik

**ZORUNLU:** Sahne kimliği yalnızca sahne açıklamasının metinsel benzerliğine göre belirlenmemelidir.

Aynı handa iki ayrı odada gerçekleşen olaylar, aynı mekân adını taşısa bile farklı sahneler olabilir. Buna karşılık aynı masada devam eden bir konuşma, birkaç tur geçmiş olsa da aynı sahne olarak kalabilir.

Yeni sahne başlatmak için aşağıdaki işaretlerden en az biri doğrulanmalıdır:

- Oyuncu/parti anlamlı biçimde başka bir konuma geçmiştir.
- Oyun içi zaman veya olay akışı sahne kesmesi gerektirecek kadar ilerlemiştir.
- Önceki katılımcı kümesi kapanmış ve yeni bir olay alanı kurulmuştur.
- Dinlenme, yolculuk, sorgu, savaş veya benzeri ayrı bir etkinlik açıkça başlamıştır.
- GM'nin yapılandırılmış sahne geçişi/olay kaydı vardır.

**Tek başına yeni sahne anlamına gelmeyenler:**

- Bir NPC'nin adının diyalogda geçmesi.
- Oyuncunun başka bir yere gitmeyi teklif etmesi veya niyetini söylemesi.
- Bir yere bakmak, kapıya yönelmek ya da yolculuğa hazırlanmak gibi henüz sonuçlanmamış girişim.
- Aynı mekânda konuşmanın konu değiştirmesi.
- Sahne özetinin farklı kelimelerle yeniden yazılması.

### 3.3 Geçişler ve kapanış

Sahne geçişi şu ayrımı korumalıdır:

1. **Niyet:** Oyuncu gitmek, yaklaşmak, ayrılmak veya başka bir yere ulaşmak istediğini söyler.
2. **Girişim:** Oyuncu hareketi/eylemi gerçekleştirmeye başlar.
3. **Sonuç:** Oyun kuralları ve kurgu koşulları eylemin tamamlandığını doğrular.
4. **Geçiş:** Yeni konum veya zaman gerçekten yürürlüğe girer ve yeni sahne bağlamı kurulur.

Anlatıcı, 1 veya 2. aşamayı 3 ve 4. aşamaya dönüştürmemelidir.

Sahne kapanışı için sahnenin bütün konuşma başlıklarının bitmiş olması gerekmez. Ancak önceki sahnenin katılımcı, yer ve olay alanı artık geçerli değilse eski bağlam yeni sahneye taşınmamalıdır.

Bir sahne kapandığında:
- eski katılımcılar otomatik olarak yeni sahneye taşınmaz;
- eski yakınlık/duyulabilirlik varsayımları devam etmez;
- önceki sahneye özgü geçici adaylar temizlenir;
- NPC'nin kalıcı belleği ve gerçekten edindiği bilgiler korunur;
- sahneye özgü geçici durum, yeni sahne kanıtı olmadan yeniden kullanılamaz.

### 3.4 İlk sürümün teknik yaklaşımı

Mevcut prototipte sahne kimliğinin ayrı ve güvenilir bir kalıcı kimlik olarak her akışta bulunduğu doğrulanmış değildir. Bu nedenle ilk prototip:

- yeni bir kalıcı sahne kimliği yazmaz;
- sahne kimliği varmış gibi uydurma bir UUID üretip kalıcı gerçek olarak kullanmaz;
- mevcut oda, tur, konum ve açık olay kanıtlarından geçici bir bağlam çıkarır;
- sahne sürekliliği belirsizse eski sahneyi otomatik sürdürmek yerine belirsizliği işaretler;
- iki ayrı tarayıcı sekmesinin oda-geneli tek bir “son aktif sahne” listesi üzerinden birbirini etkilemesine dayanmaz.

Kalıcı sahne kimliğine geçiş ancak ayrı bir tasarım ve çoklu sekme/yarış koşulu testi sonrasında ele alınır.

## 4. Katılımcı modeli: kim nerede?

Her NPC, anlatı değerlendirmesinde aşağıdaki dört durumdan yalnızca biriyle ele alınır:

| Durum | Tanım | Anlatı davranışı |
|---|---|---|
| \`present\` / sahnede | Bu sahneye ait doğrudan ve güncel kanıt var | Duyabilir, görebilir veya eyleme katılabilir; kanal sınırları yine uygulanır |
| \`nearby\` / yakında | Yakınlık veya erişilebilirlik için kanıt var; sahne katılımı kanıtlanmamış | Otomatik olarak konuşmaya/olaya katılmaz |
| \`mentioned\` / anıldı | Adı veya hakkında bilgi metinde geçti | Sahnede olduğu varsayılmaz; tepki vermez |
| \`unknown\` / bilinmiyor | Mevcudiyet için yeterli kanıt yok | Yokluğu da varlığı da kesinleştirilmez |

### 4.1 \`present\` için kabul edilen kanıtlar

Aşağıdaki kanıtlar, geçerlilikleri mevcut tur ve sahneyle sınırlı olmak kaydıyla kullanılabilir:

- Sunucu tarafından doğrulanmış, hâlen etkin çatışmanın NPC katılımcı kaydı.
- Mevcut sahneye açıkça yerleştirilmiş ve kaynağı belli GM/oyun olayı.
- Mevcut turda gerçekleştiği doğrulanmış giriş, çıkış veya doğrudan etkileşim olayı.
- O NPC'nin sahneye katıldığını belirten, oyun tarafından oluşturulmuş yapılandırılmış katılımcı kaydı.
- Olayın gözlem koşullarını doğrulayan açık tanıklık kaydı.

Her kanıtın kapsamı, zamanı ve kaynağı bulunmalıdır. Eski bir sahneden kalan bayrak veya belirsiz bir NPC metin alanı tek başına güncel kanıt değildir.

### 4.2 \`present\` kanıtı sayılmayanlar

Aşağıdakiler mevcudiyet kanıtı değildir:

- NPC adının sahne metninde, oyuncu mesajında veya görev özetinde geçmesi.
- NPC'nin bulunduğu bilinen bir yer adının sahne metninde bulunması.
- NPC'nin geçmişte o yerde görülmüş olması.
- NPC'nin aktif görev veya ilişki listesinde bulunması.
- İlgili NPC'nin başka bir karakter tarafından çağrılması veya davet edilmesi.
- Yapılandırılmış kaynağı ve geçerlilik süresi olmayan \`in_scene\`, \`present\` benzeri serbest alanlar.
- Sadece modelin “burada olması mantıklı” değerlendirmesi.

### 4.3 \`nearby\` sınırı

Yakında olmak, sahnede olmak değildir.

Bir NPC'nin aynı binada, sokakta veya yerleşimde bulunması; o NPC'nin konuşmayı duyabildiğini, kapalı bir odadan haberdar olduğunu veya olayın parçası olduğunu kanıtlamaz.

Yakınlık değerlendirmesi şu soruları ayrı ayrı ele almalıdır:
- Fiziksel erişim mümkün mü?
- Ses/ışık/görüş hattı gerçekten var mı?
- Kapı, duvar, mesafe, gürültü veya başka engel var mı?
- NPC'nin o anda orada olduğuna dair güncel kanıt var mı?

Bu sorular cevaplanamıyorsa \`nearby\` sonucu bile kesinleştirilmemeli; \`unknown\` kullanılmalıdır.

### 4.4 Katılımcı sınırı ve sessiz düşürmeme

Mevcut bağlam seçicisindeki 8 NPC sınırı ilk testlerde korunabilir; bu, ürün için kanıtlanmış ideal sayı değildir.

Sekizden fazla NPC bulunduğunda:
- aktif çatışmanın doğrulanmış katılımcıları;
- oyuncuyla doğrudan etkileşim kuran NPC'ler;
- sahnenin çözümü için zorunlu olan diğer kanıtlı katılımcılar

önceliklendirilir.

Sınır nedeniyle dışarıda kalan NPC sessizce “yok” sayılmaz. Bağlamın dışında bırakıldığı iç denetimde belirtilir. Seçilmeyen NPC'ye diyalog, eylem, bilgi aktarımı veya tepki yazılmaz.

## 5. Bilgi modeli: NPC neyi, nasıl öğrendi?

### 5.1 Temel ayrım

Bir bilginin anlatıda bulunması ile bir NPC'nin o bilgiyi öğrenmesi farklı şeylerdir.

Bilgi değerlendirmesi üç ayrı düzeyi korumalıdır:

1. **Dünya gerçeği:** Oyunda gerçekten doğru olan veya oyun hafızasında kayıtlı bulunan olgu.
2. **NPC bilgisi/inancı:** Belirli NPC'nin öğrendiği, duyduğu, okuduğu veya çıkarsadığı şey.
3. **NPC yorumu:** NPC'nin bu olguya verdiği kişisel anlam; yanlış, eksik veya önyargılı olabilir.

Bir NPC'nin inancı dünya gerçeği olarak kaydedilmez. Bir söylenti doğrulanmış bilgi sayılmaz. Bir çıkarım kesin bilgiye dönüştürülmez.

### 5.2 Bilgi edinme kanalları

Her bilgi edinme olayı aşağıdaki kanallardan biriyle açıklanabilmelidir:

| Kanal | Gerekli koşul | Varsayılan güven |
|---|---|---|
| Gördü | NPC olay anında uygun görüş/algı koşulundaydı | Gördüğü bölüm için yüksek |
| Duydu | Ses NPC'ye ulaşabilecek koşullardaydı | Duyulabilen içerik kadar |
| Kendisine söylendi | Bilgi NPC'ye doğrudan iletildi | Söylenen iddia kadar; doğruluk garantisi yok |
| Okudu | NPC ilgili yazılı/kayıtlı kaynağa erişti | Metinde yazan içerik kadar |
| Çıkarım yaptı | Bilinen olgular ve makul akıl yürütme var | Çıkarım olarak tutulur; kesin olgu değildir |
| Söylenti aldı | Bilgi dolaylı kaynaktan ulaştı | Kaynağın güvenilirliği kadar; söylenti niteliği korunur |

Bir bilginin edinilmesi için en azından şu sorular cevaplanmalıdır:
- Hangi NPC öğrendi?
- Hangi olgu veya iddia öğrenildi?
- Hangi olay bunu mümkün kıldı?
- Hangi kanaldan ulaştı?
- Olay hangi turda/sahnede gerçekleşti?
- NPC bunu doğrudan mı biliyor, inanıyor mu, yoksa şüphe mi ediyor?

### 5.3 Olay ve alıcı kanıtı

**ZORUNLU:** Bilgi güncellemesi tek bir kanıtlanabilir edinme olayına bağlanmalıdır.

Örneğin oyuncu A, NPC Veyr'e Neris'in adını ve geçmişini anlatırsa, Veyr'in bu konuşmadan duyduğu iddialar onun bilgisine eklenebilir. Yakındaki başka bir NPC'nin bunu duyduğu ayrıca kanıtlanmadıkça ona bilgi yazılamaz.

GM yanıtında NPC adı, ipucu başlığı ve “öğrendi/duydu” fiilinin farklı paragraflarda geçmesi, aynı edinme olayını kanıtlamaz.

Sadece tüm yanıt metninde kelime araması yaparak bilgi edinme kararı verilmemelidir. Eşleşme aynı olay, aynı alıcı ve aynı kanal bağlamında olmalıdır.

### 5.4 Gizlilik ve bilgi sızıntısı

- Bir NPC'nin bildiği, diğer tüm NPC'lerin bildiği anlamına gelmez.
- Bir oyuncuya özel olarak anlatılan bilgi, diğer oyuncu karakterlerine otomatik aktarılmaz.
- Oyuncu karakterlerinin birbirinden haberdar olup olmadığı, oyun içindeki paylaşım/duyma kanıtına bağlıdır.
- Gizli gündem, arka plan, gerçek niyet ve sırlar yalnızca uygun bakış açısından anlatılabilir.
- Anlatı Yönetmeni GM'nin sahip olduğu tüm bilgileri oyunculara veya NPC'lere açamaz.
- Sahne dışındaki NPC'ye yalnızca sahne içi anlatı metninden bilgi verilemez.

### 5.5 Bilinmiyor ile habersiz arasındaki fark

Bir NPC'nin bir bilgiyi bildiğine dair kayıt bulunmaması, onun kesinlikle bilmediğini kanıtlamaz. Bu iki durum ayrılmalıdır:

- **Bilinmiyor:** Kayıt/kanıt yok; bilgi seviyesi hakkında hüküm verilemez.
- **Habersiz olduğu doğrulanmış:** Olay ve erişim sınırları, NPC'nin bu bilgiyi edinmediğini açıkça gösteriyor.

Mevcut V4 \`unaware_fact_refs\` alanı yalnızca belirli doğrulama koşulları sağlanıyorsa kullanılmalıdır. Eksik kayıtları topluca “habersiz” olarak yazmak yasaktır.

### 5.6 Mevcut V4 alanı ile uyumluluk

\`ne.v=2.state_updates.npc_knowledge_updates\` mevcut sözleşmede vardır. Bu belge, alanın yok olduğunu iddia etmez ve ilk aşamada yeni bir kök alan önermemektedir.

Ancak mevcut \`knowledge_npc_id\`, \`known_fact_refs\`, \`learned_fact_refs\`, \`unaware_fact_refs\` alanları tek başlarına kaynak olay, alıcı, tanık veya algı kanalını taşımamaktadır. Bu nedenle:

- İlk prototipte edinme kanıtı açıkça mevcut bağlamdan doğrulanamıyorsa yeni öğrenme yazılmaz.
- Sırf yanıt metninde isim/olgu/öğrenme fiili eşleşti diye bilgi güncellemesi üretilmez.
- \`known_fact_refs\` yalnızca önceki kanıtlı bilgi ile aynı edinme olayında doğrulanmış yeni bilgi üzerinden genişletilir.
- \`unaware_fact_refs\` ancak gerçekten doğrulanmış habersizlik koşuluyla kullanılır.
- Daha ayrıntılı olay kökeni ileride gerekli görülürse ayrı bir şema önerisi hazırlanır; bu sözleşme tek başına SQL veya V4 değişikliği yetkisi vermez.

### 5.7 Mevcut bağlam RPC'sine ilişkin güvenlik notu

İncelenen A16.32 SQL kaynak dosyasındaki \`dnd_get_narrative_context_v1\`, adı “get” olsa da oda kapsamındaki \`narrative_session_state\` satırına aktif NPC ve olgu referanslarını yazmaktadır. Aynı oda için iki sekme/istek bu ortak satırı art arda değiştirebilir. Ayrıca \`active_scene_fact_refs\` kümesinin tüm hafıza ipuçlarından türetilmesi, bunların hepsinin sahneye ait olduğu anlamına gelmez.

Bu nedenle ilk Anlatı Yönetmeni denemesi:
- tek bir oda-geneli “son istek” durumunu güvenilir sahne gerçeği saymamalı;
- etkin sahne kanıtı ile tüm kampanya ipuçlarını birbirine karıştırmamalı;
- aynı anda iki sekmeden gelen bağlamların birbirine karışmadığını test etmeden kalıcı oturum yazımına dayanmamalıdır.

Bu kaynak incelemesi dosyada bulunan SQL metnine ilişkindir; canlı Supabase'de aynı fonksiyonların dağıtımda olduğu doğrulanmış değildir.

## 6. Sahne amacı ve anlatı planı

### 6.1 Birincil amaç

Anlatı üretiminden önce sahnenin birincil işlevi belirlenir. Birden fazla işlev olabilir; fakat o turda hangisinin önde olduğu açık olmalıdır.

Örnek işlevler:
- gündelik konuşma ve ilişki kurma;
- pazarlık, ikna veya sosyal gerilim;
- romantik yakınlaşma veya duygusal yüzleşme;
- keşif ve çevresel gözlem;
- araştırma, ipucu toplama ve çıkarım;
- çatışma ve taktik karar;
- dinlenme, yolculuk veya geçiş;
- sonuç değerlendirme ve dramatik dönüm noktası.

Bu sınıflar yeni bir V4 alanı değildir. Anlatı planlaması için kullanılan iç sınıflandırmadır.

### 6.2 Sahne işlevini olayın adından çıkarma

Bir sahne, içinde geçen kelimelere göre değil gerçek oyuncu eylemi ve mevcut durumuna göre sınıflandırılmalıdır.

- “Kılıç” kelimesi geçti diye sahne savaş değildir.
- “Seni özledim” denmesi tek başına romantik ilerleme değildir.
- “Şuraya bakıyorum” demek keşfin başarılı olduğu anlamına gelmez.
- “Onu ikna etmeye çalışıyorum” demek iknanın başarıldığı anlamına gelmez.

### 6.3 Tur öncesi sahne planı

Anlatı Yönetmeni her turda aşağıdaki kısa değerlendirmeyi yapmalıdır:

1. **Başlangıç durumu:** Sahnenin kesinleşmiş yer, zaman, katılımcı ve olay durumu.
2. **Oyuncu katkısı:** Her oyuncunun bu turda yaptığı ayrı eylem/konuşma/girişim.
3. **Çözülmüş sonuçlar:** Zar ve oyun mantığıyla kesinleşmiş sonuçlar; henüz çözülmemiş girişimlerden ayrı.
4. **Aktör tepkileri:** Hangi NPC'nin hangi eyleme makul biçimde yanıt verebileceği.
5. **Sahne vuruşu:** Bu turda değişmesi gereken veya bilinçli olarak sabit kalması gereken şey.
6. **Karar alanı:** Sonraki anlamlı seçimin kimde olduğu.
7. **Anlatım bütçesi:** Gereken açıklama, diyalog, tepki ve atmosfer hacmi.

Bu planın tamamı oyuncuya gösterilmek zorunda değildir; plan, anlatının tutarlılığını sağlar. Gizli NPC gündemi ve sürpriz bilgileri oyuncuya açık bir özet olarak dökülmemelidir.

### 6.4 Sahne vuruşu ve dramatik baskı

Her turda yeni bir kriz, tehdit, sır, kavga veya büyük olay yaratılması gerekmez.

Bir sahne vuruşu şu sonuçlardan herhangi biri olabilir:
- yeni bir bilgi öğrenilmesi;
- bir ilişkinin küçük ama anlamlı biçimde değişmesi;
- bir karakterin sınır koyması;
- oyuncunun eyleminin sonucunun görünür olması;
- çevrenin yeni bir ayrıntısının fark edilmesi;
- kararın oyuncuda kalması;
- hiçbir büyük değişiklik olmaması ve sahnenin doğal biçimde sürmesi.

**ZORUNLU:** Anlatı motoru sırf turu “ilginç” kılmak için dışarıdan kriz üretmemelidir. Sükûnet de geçerli bir sahne sonucudur.

## 7. Karakter sesi, ilişki ve romantik gelişim

### 7.1 NPC sesi

NPC konuşmaları yalnızca isim ve sıfatla farklılaştırılmaz. Her önemli NPC için mümkün olduğunda şu boyutlar korunur:
- kelime seçimi ve cümle ritmi;
- doğrudanlık/dolaylılık;
- mizah, suskunluk veya resmiyet;
- güven, korku, gurur, çıkar ve değerler;
- bilgi sınırları;
- o anki amaç ve risk algısı.

Karakterin sesi sahneye göre değişebilir ama kimliği sebepsiz değişmemelidir.

### 7.2 Bağımsız irade

NPC'ler oyuncuyu memnun etmek için otomatik olarak onay vermez. Kendi hedefleri, sınırları, çıkarları, korkuları ve yanlış değerlendirmeleri vardır.

NPC'nin oyuncuyla iş birliği yapması, reddetmesi, konuyu değiştirmesi veya konuşmayı bitirmesi karakter gerekçesine dayanmalıdır. Bu gerekçe, oyuncunun henüz bilmediği sırları açığa çıkarmadan anlatılabilir.

### 7.3 Romantik gelişim

Romantik yakınlaşma tek bir iltifat, başarılı ikna veya olumlu cevapla otomatik yükselmez.

İlerleme; karşılıklı güven, tutarlı davranış, kırılganlık, ortak deneyim, sınırların gözetilmesi ve karakterin kişisel değerleriyle uyum üzerinden şekillenir.

Romantik sahnede:
- karşı tarafın tepkisine anlamlı alan bırakılır;
- duygusal değişim küçük işaretlerle gösterilebilir;
- sessizlik, tereddüt veya geri çekilme de geçerli tepkidir;
- oyuncunun karakteri adına duygu/karar yazılmaz;
- her romantik etkileşim bir ödül, itiraf veya ilişki seviyesi artışına zorlanmaz.

## 8. Anlatım uzunluğu, ayrıntı ve tempo

### 8.1 Sabit hedef yok

Her GM turu için sabit karakter hedefi kullanılmaz. 450–900 karakter aralığı kalite hedefi değildir.

Anlatım uzunluğu şu etkenlerin toplamına göre belirlenir:
- olay sayısı ve karmaşıklığı;
- turdaki oyuncu sayısı ve oyuncu eylemleri;
- konuşan/tepki veren NPC sayısı;
- duygusal veya dramatik önem;
- çevresel keşif ihtiyacı;
- mekanik sonuçların açıklık gereksinimi;
- oyuncuya bırakılması gereken karar alanı.

Gereksiz tekrar, aynı duyguyu farklı cümlelerle yeniden anlatma ve sırf atmosfer yaratmak için uzatma yapılmaz.

### 8.2 Araştırma hipotezleri

Aşağıdaki hacimler yalnızca test başlangıç aralıklarıdır; zorunlu hedef veya kalite puanı değildir:

| Sahne biçimi | Araştırma aralığı |
|---|---:|
| Selamlaşma / kısa tepki | 200–700 karakter |
| Olağan konuşma | 400–1.200 karakter |
| Anlamlı sosyal etkileşim | 600–1.600 karakter |
| Romantik / duygusal gelişim | 800–2.500 karakter |
| Keşif / çevresel inceleme | 500–1.600 karakter |
| Çok aktörlü çatışma turu | 800–3.500 karakter |
| Büyük dramatik dönüm noktası | 1.000–3.500 karakter |

Aralıkların dışına çıkmak hata değildir. Sahne gerektiriyorsa daha kısa veya uzun anlatı üretilebilir; teknik sınırların doğrulanması ayrı konudur.

### 8.3 Teknik sınır ve test ayrımı

İncelenen A16.33.6 prototipinde yanıt ayrıştırıcısı anlatı alanına 2.500 karakter sınırı uygulamaktadır. Bu, V4 metin sözleşmesinin doğal veya değişmez limiti olarak yorumlanmamalıdır.

Araştırma dalında önerilen deney:
- 2.500–5.000 karakter arasındaki anlatıları geçici ve yapılandırılabilir test sınırıyla uçtan uca denemek;
- ayrıştırma, önizleme, kopyalama, kaydetme, ekranda gösterim, arşivleme ve yeniden deneme yollarını ayrı ayrı doğrulamak;
- 5.000 üzerini testte reddetmek veya açık hata döndürmek;
- Unicode/Türkçe karakterleri, uzun diyalogları ve çok oyunculu sonuçları denemek.

Bu deney başarılı olsa bile 5.000 karakter otomatik olarak nihai ürün limiti olmaz. Sınırsız anlatım kararı da verilmiş değildir.

Oyuncudan gelen GM aktarım paketinin yaklaşık 9.000 karakter sınırı ayrı bir yöndür; GM yanıtının uzunluğuyla karıştırılmamalıdır.

### 8.4 Sahne türüne göre anlatım ritmi

- **Sohbet:** Diyalog ağırlıklı, kısa jest ve çevre ayrıntısı; her cümleye açıklama eklenmez.
- **Romantizm:** Reaksiyon, beden dili, tereddüt ve alt metin için alan; duyguyu oyuncu adına sonuçlandırmadan.
- **Keşif:** Duyusal ayrıntı ve mekânsal ipuçları; oyuncunun henüz incelemediği şeyi otomatik keşfetmeden.
- **Savaş:** Kimin ne yaptığı ve doğrulanmış sonuçları açıkça belirt; saldırı betimlemelerini süs uğruna uzatma; çoklu aktörleri atlama.
- **Dramatik olay:** Öncesi/sonrası ve karakter tepkilerine yer ver; oyuncunun karar alanını kapatma.
- **Geçiş:** Zaman/mesafe değişimini anlaşılır kıl; yolculuğun bütün ara anlarını gereksiz yere anlatma.

### 8.5 2.500 karakter önizleme davranışı

Mevcut uygulama sınırı kaldırılmadan önce, kullanıcıya “hedef uzunluğun dışında” gibi kaliteyi yanlış temsil eden mesaj gösterilmemelidir. Teknik sınır ile anlatı tavsiyesi farklı şeylerdir.

Uzunluk yüzünden kesilme oluyorsa:
- metin sessizce kırpılmamalı;
- kullanıcıya hangi aşamada ve kaç karakterde reddedildiği açık olmalı;
- kopyalanan metin ile önizlenen metin byte/karakter açısından aynı içerik olmalı;
- başarısız tekrar denemesi mekanik işlemleri ikinci kez uygulamamalıdır.

## 9. Oyuncu eylemi, sonuç ve irade sınırları

Anlatı motoru her oyuncu katkısını aşağıdaki durumlarla ayırır:

| Durum | Anlam |
|---|---|
| Niyet | Oyuncunun yapmak istediği şey |
| Girişim | Eylemi gerçekleştirmek için yaptığı hamle |
| Çözülmüş sonuç | Kurallar/zar/ortam koşullarıyla kesinleşen sonuç |
| Açık sonuç | Henüz belirlenmemiş veya oyuncu kararı bekleyen nokta |

Örnek: “Kapıyı açmaya çalışıyorum” kapının açıldığı anlamına gelmez. “Neris'i ikna edeceğim” Neris'in ikna olduğu anlamına gelmez. “Kılıcımı çekiyorum” saldırının isabet ettiği anlamına gelmez.

Çok oyunculu sahnede:
- her oyuncunun hamlesi ayrı korunur;
- oyuncuların birbirine zıt eylemleri sessizce tek sonuca birleştirilmez;
- bir oyuncunun eylemi diğerinin niyetini otomatik iptal etmez;
- çelişkili veya zamanlama bakımından çözülemeyen hamleler açıkça belirtilir ve gerekli karar/çözüm beklenir;
- iki veya üç oyuncunun eylemleri anlatım bütçesi bahanesiyle kaybolmaz.

Anlatıcı oyuncunun karakterine iç ses, rıza, duygu, karar veya gelecekteki eylem atamaz. Gözlemlenebilir dış sonuçları anlatabilir.

## 10. Savaş ve mekanik durumun anlatıya aktarılması

Savaşta anlatı, mekanik kaydın yerine geçmez.

- Saldırı, hasar, kurtarma, durum etkisi ve sıra bilgisi doğrulanmış oyun çıktısından okunur.
- GM/NPC zarları mevcut GM sorumluluğuna göre yürütülür.
- Oyuncu zarları oyuncu tarafından sağlanır.
- Her doğrulanmış eylem en az bir kez anlatıda temsil edilir.
- Aynı eylem iki defa olmuş gibi anlatılmaz.
- Başarısızlık, kısmi başarı ve başarı gerçek sonucu değiştirmeden betimlenir.
- Anlatı metni mekanik değeri değiştiren yeni bir hüküm üretmez.

Çok aktörlü savaşta anlatıcı önce eylem listesini doğrular, sonra bunları anlaşılır bir sırayla anlatır. Estetik akıcılık için aktör veya sonuç atlanamaz.

## 11. Hata ve belirsizlik politikası

Anlatı Yönetmeni aşağıdaki durumlarda eksik veriyi uydurmak yerine sınırını açıkça korur:

- NPC'nin sahnede olup olmadığı kanıtlanamıyorsa onu konuşturmaz veya tepki verdirtmez.
- NPC'nin bir bilgiyi öğrenip öğrenmediği bilinmiyorsa bilgi güncellemesi yapmaz.
- Sahne geçişinin tamamlandığı kesin değilse yeni konumu gerçekleşmiş kabul etmez.
- Zar/eylem sonucu yoksa başarı veya başarısızlık icat etmez.
- İki oyuncu eylemi çelişiyorsa sessizce birini seçmez.
- Teknik sınır nedeniyle yanıt kaydedilemiyorsa içeriği sessizce kesmez.
- Bilinmeyen bir veri alanını varsayılan doğru kabul etmez.

Belirsizlik, gerektiğinde GM'ye kısa ve eyleme dönük biçimde bildirilir. Oyuncuya gösterilen hikâye akışında teknik ayrıntılar gereksiz yere sergilenmez.

## 12. Üretim öncesi değerlendirme çıktısı

İlk prototipte Anlatı Yönetmeni'nin iç değerlendirmesi aşağıdaki kavramsal yapıyla temsil edilebilir. Bu, **yeni bir V4 yanıt şeması değildir** ve ilk aşamada oyuncuya gösterilen JSON olarak üretilmesi gerekmez.

\`\`\`text
SceneContext
  scene_status: confirmed | uncertain
  scene_continuity: continue | transition | unresolved
  location: verified reference or unknown
  game_time: verified value or unknown
  purpose_primary: one scene purpose
  purpose_secondary: optional purposes
  participants:
    - actor_id
      role: player | npc
      presence: present | nearby | mentioned | unknown
      evidence_ref: specific source or none
      validity: current | stale | unknown
  player_actions:
    - player_id
      intent
      attempt
      resolved_outcome
      unresolved_questions
  knowledge_events:
    - npc_id
      fact_ref
      channel
      source_event_ref
      recipient_or_witness_evidence
      epistemic_status: knows | believes | suspects | rumor
  scene_beat: what changes or deliberately does not change
  agency_boundary: next meaningful decision owner
  narration_plan:
    focus
    required_reactions
    required_facts
    pacing
    approximate_size: estimate, not quota
\`\`\`

**Kural:** Her alanın kaynağı yoksa değer uydurulmaz. \`unknown\` veya boş liste, sahte kesinlikten daha iyidir.

## 13. Kabul testleri

Sözleşme uygulamaya geçirilmeden önce aşağıdaki testlerin tamamı otomatik veya tekrarlanabilir manuel testle doğrulanmalıdır.

### Sahne kimliği ve geçiş

- **SC-01:** Oyuncu NPC'nin adını anar; NPC katılımcı listesine eklenmez.
- **SC-02:** Oyuncu bir yere gitmek istediğini söyler; hareket sonucu doğrulanmadan sahne değişmez.
- **SC-03:** Doğrulanmış konum değişikliği sonrası eski sahne katılımcıları otomatik taşınmaz.
- **SC-04:** Aynı yerdeki konuşma konusu değişir; yeni sahne zorla oluşturulmaz.
- **SC-05:** Aynı yer içindeki ayrı oda/kapalı alan, kanıt varsa ayrı sahne kabul edilir.
- **SC-06:** Eski sahneden kalan \`in_scene\` benzeri alan, güncel kanıt olmadan katılımcı oluşturmaz.

### Katılımcı ve algı

- **SC-07:** Aktif ve doğrulanmış çatışma katılımcıları mevcut sahneye alınır.
- **SC-08:** Yakındaki NPC otomatik olarak konuşmayı duymuş sayılmaz.
- **SC-09:** Duvar/kapı/mesafe/gürültü engeli olan olay NPC bilgisine yazılmaz.
- **SC-10:** Sekizden fazla adayda öncelik politikası uygulanır; düşürülen NPC sessizce “yok” sayılmaz.
- **SC-11:** Sahne dışındaki NPC anlatıda tepki vermez.

### Bilgi edinimi ve mahremiyet

- **SC-12:** Oyuncunun bir NPC'ye doğrudan söylediği bilgi yalnızca kanıtlı alıcıya yazılır.
- **SC-13:** Aynı sahnedeki diğer NPC'lere dinleme kanıtı olmadan bilgi sızmaz.
- **SC-14:** GM yanıtında NPC adı, ipucu başlığı ve öğrenme fiili farklı cümlelerde geçse bile bilgi edinimi kabul edilmez.
- **SC-15:** Çıkarım, kesin bilgi yerine inanç/şüphe olarak kalır.
- **SC-16:** Söylenti, doğrulanmış dünya gerçeğine dönüşmez.
- **SC-17:** Kanıt bulunmaması, otomatik \`unaware\` kaydı üretmez.

### Sahne amacı, tempo ve anlatım

- **SC-18:** Basit sohbet gereksiz kriz veya uzun atmosfer paragrafı üretmez.
- **SC-19:** Anlamlı romantik sahne, karakter tepkileri için yeterli alan bulur; otomatik ilişki artışı üretmez.
- **SC-20:** Keşif sahnesi gözlemlenebilir ayrıntılar sunar; incelenmemiş sırları otomatik açmaz.
- **SC-21:** Çok aktörlü savaşta her doğrulanmış oyuncu/NPC eylemi temsil edilir.
- **SC-22:** Büyük dramatik olay gerekliyse kısa karakter kotasına zorlanmaz.
- **SC-23:** Her tur yeni kriz yaratmak zorunda değildir; sahne doğal biçimde sürebilir.
- **SC-24:** Aynı duygu/olay gereksiz eşanlamlı cümlelerle tekrar edilmez.

### Oyuncu iradesi ve çok oyunculu bütünlük

- **SC-25:** Girişim, doğrulanmış sonuç olmadan başarıya çevrilmez.
- **SC-26:** Oyuncu karakterinin iç düşüncesi veya kararı anlatıcı tarafından yazılmaz.
- **SC-27:** İki oyuncunun çelişkili hamlesi sessizce birleştirilmez.
- **SC-28:** Üç oyuncunun tüm hamleleri çıktıda korunur.

### Teknik akış ve yarış koşulları

- **SC-29:** 2.500–5.000 karakter aralığı araştırma sınırıyla ayrıştırma ve önizlemeden geçer.
- **SC-30:** Uzun anlatı kopyalama, kaydetme, görüntüleme ve arşivleme aşamalarında kesilmez.
- **SC-31:** Uzun anlatı başarısız tekrar denemesinde mekanik işlemler ikinci kez uygulanmaz.
- **SC-32:** Türkçe karakterler ve emoji/Unicode metin bozulması olmadan korunur.
- **SC-33:** Aynı oda için eşzamanlı iki bağlam isteği birbirinin katılımcı veya bilgi durumunu ezmez.
- **SC-34:** Oda-geneli ortak oturum satırı, test edilmeden tek isteğin sahne gerçeği olarak kullanılmaz.

### Test sonucu değerlendirmesi

Bir testin “geçti” demesi, şu iki sonuçtan hangisinin doğrulandığını açıkça belirtmelidir:

- **İhlali yakaladı:** Bilinen hatalı davranış doğru biçimde tespit edildi.
- **Davranışı doğruladı:** Yeni davranışın beklenen şekilde çalıştığı gösterildi.

Bilinen kusuru yeniden üreten testin yeşil olması, kusurun giderildiği anlamına gelmez.

## 14. Uygulama aşamaları ve güvenli ilerleme

### Aşama 0 — Tasarım incelemesi

- Bu sözleşme ve ilişkili iki tasarım belgesi birlikte incelenir.
- Belirsiz veya çelişkili kurallar düzeltilir.
- Henüz uygulama ve canlı veri değişikliği yapılmaz.

### Aşama 1 — Saf sahne bağlamı çözümleyicisi

Araştırma dalında mevcut girdileri okuyan, yan etkisiz bir fonksiyon hazırlanır. Fonksiyon:
- NPC katılımcılarını kanıta göre sınıflandırır;
- sahne devamı/geçiş/belirsizlik kararını verir;
- oyuncu niyet/girişim/sonuç ayrımını korur;
- bilgi edinme olaylarını yalnızca kanıt varsa listeler;
- sahnenin birincil amacını ve anlatı planı ipuçlarını çıkarır.

Bu aşamada veritabanına yazma, RPC çağrısı veya kalıcı hafıza mutasyonu yapılmaz.

### Aşama 2 — Anlatı prompt'una kontrollü aktarım

Saf çözümleyici testleri geçerse geçici \`SceneContext\` anlatı üretim talimatına eklenir.

- V4 kök sözleşmesi aynı kalır.
- Yeni kalıcı alan eklenmez.
- NPC bilgi güncellemesi fail-closed davranır.
- Eski anlatı akışıyla karşılaştırmalı senaryolar çalıştırılır.
- Gerekirse özellik bayrağıyla yalnızca araştırma dalında açılır.

### Aşama 3 — Uçtan uca ve eşzamanlılık denetimi

- SC-01–SC-34 testleri tamamlanır.
- Uzun anlatı testi parse → preview → copy → save → display → archive yolunun tamamını kapsar.
- İki sekme/iki istek yarış koşulu gerçek PostgreSQL/Supabase test ortamında doğrulanır.
- Canlı ortama geçiş için ayrı karar ve dağıtım planı gerekir.

### Aşama 4 — Şema ihtiyacının kanıtlanması

Ancak önceki aşamalar tamamlandıktan sonra aşağıdakilerin gerçekten gerekli olup olmadığı kararlaştırılır:
- kalıcı sahne kimliği/revizyonu;
- olay kökenli NPC mevcudiyet kaydı;
- bilgi edinme olay kaynağı, alıcı ve algı kanalı;
- oda-geneli yerine istek/sahne kapsamlı anlatı oturumu.

Gereksinim kanıtlanmadan tablo, RPC veya V4 alanı eklenmez.

## 15. İlk sürümün kapsam dışı konuları

Bu sözleşme tek başına şunları yapmaz:
- canlı Supabase verisini veya şemasını değiştirmek;
- mevcut kullanıcı kampanyalarını yeniden yazmak;
- harita veya mekân motorunun sorumluluklarını devralmak;
- büyü kütüphanesi/kuralları araştırmasını değiştirmek;
- NPC ilişkileri için yeni puan veya romantizm metriği icat etmek;
- her tur gizli bir “hikâye puanı” hesaplamak;
- her sahneye zorunlu dramatik hedef koymak;
- bütün bilinmeyenleri model tahminiyle tamamlamak.

## 16. Nihai karar

Anlatı Yönetmeni'nin güvenilirliği, önce neyi bilmediğini bilmesine bağlıdır.

Bu nedenle V1 için bağlayıcı sıra şudur:

1. Sahnenin devam edip etmediğini ve nerede olduğunu belirle.
2. Katılımcıları yalnızca güncel kanıta göre seç.
3. Her NPC'nin bilgi sınırını kaynak olay ve algı kanalıyla koru.
4. Oyuncu niyetini, girişimini ve doğrulanmış sonucunu ayır.
5. Sahnenin işlevine uygun vuruş ve tempo belirle.
6. Gereken kadar anlat; sabit karakter kotasına uyma.
7. Mekanik sonuçları yalnızca doğrulanmış oyun durumundan aktar.
8. Belirsizliği uydurma bilgiyle kapatma.

**İlk teknik teslimat:** Aşama 1 için saf \`SceneContext\` çözümleyicisi ve SC testlerinin uygulanmasıdır. Bu testler geçmeden prompt davranışını genişletmek veya veritabanı tarafında değişiklik yapmak doğru sonraki adım değildir.
