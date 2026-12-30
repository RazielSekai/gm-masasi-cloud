# D&D 5e 2014 — Kanguen Kural Kapsam Denetimi

**Durum tarihi:** 30 Aralık 2026 — main başlangıç commit'i 09daf1ec08c553ebfd3d42db1861cfbed1f59efb  
**Kural sürümü:** D&D 5e 2014 (PHB 2014); 2024 kural metinleri bu denetime dahil değildir.  
**Ana kaynak:** [5eTürkçe / Kanguen — Quick Reference](https://kanguen.github.io/quickreference.html#quickreference,0)  
**Kaynak veri:** [quickreference.json](https://github.com/kanguen/kanguen.github.io/blob/master/data/quickreference.json)  
**Kaynak blob SHA:** `584120bf97003eccf2f4bf5a515a34873b3b87f0`

Bu dosya Kanguen sol menüsündeki beş kural bölümünün eksiksiz kapsam listesidir. Başlık adları ve kaynak tablo/başlık varlığı izleme amacıyla tutulur; Kanguen'in çevrilmiş açıklama paragrafları burada kopyalanmaz. Her kuralın kodda bulunması tek başına tamamlandığı anlamına gelmez: üretim yoluna bağlı olması ve regresyon/entegrasyon kabul testinden geçmesi gerekir.

## Durum etiketleri

- **CANLIDA DOĞRULANDI:** Kod main dalında, ilgili CI kabulü başarılı, gereken production migration ve Edge Function dağıtımı doğrulanmış. Arayüz davranışı yalnızca yayımlanmış statik dosya da doğrulanmışsa bu etikete dahildir.
- **MAIN'DE — CANLI BEKLİYOR:** Kod ve testler main dalında; gerekli production migration, Edge Function veya yayımlanmış oyuncu arayüzü henüz doğrulanmamış.
- **KISMİ:** Mekaniğin yalnızca belirli bir yolu çalışıyor; kalan sınıf/eylem/hedef/durum yolları açıkça belirtilir.
- **KATALOG / ARAŞTIRMA:** Kayıt, kural verisi veya araştırma mevcut; otomatik oyun sonucu değildir.
- **EKSİK:** Üretim kural zincirinde uygulanmış ve kabul edilmiş mekanik yok.

> **Tamamlanma politikası:** Merge, CI veya migration dosyasının repoda bulunması tek başına “bitti” değildir. Her özellik, gerekli canlı dağıtım ve üretim doğrulaması da tamamlandığında kapatılır.


## 0.3 — Canlı ve ana dal kanıt özeti (29 Aralık 2026)

Üretim Supabase projesi bfngnzjgozrlpaavlhjk ACTIVE_HEALTHY. PR #140/#142 ile menzilli silah normal/uzun menzil sınırları; PR #146 ile Fırlatma, Erişim, görünür yakın düşman dezavantajı ve menzilli büyü saldırısı dezavantajı main'e alındı ve iki yeni production migration uygulandı (`20261229190931`, `20261229190937`). Canlı doğrulama: saldırı RPC ACL'leri, anon kapalı/authenticated açık; LOS yardımcı fonksiyonu istemciye kapalı; duvar/ızgara görüş testleri başarılı.

**Üretimde migration kaydı bulunan D&D 2014 dilimleri:**
- Zırh saldırı/zar kuralları; Ağır silah/Küçük boy; Cephane ve atomik mühimmat tüketimi.
- İki El/Çok Yönlü tutuş; iki silah bonus eylemi; Ekstra Saldırı/Kurmalı.
- Ölüm kurtarma; sahne ızgara mesafesi.
- Savaşçı İkinci Rüzgâr; Paladin Kutsal Dokunuş; Düzenbaz Gizli Saldırı (uygun vuruşta erteleme/seçim dahil); Barbar Öfkesi.
- V5 atomik büyü atımı, S-02 büyü saldırı makbuzları, konsantrasyon yaşam döngüsü.
- Düzenbaz Kurnaz Eylem hareket RPC'si (şimdilik Atıl yolu).
- Cure Wounds ve Healing Word çekirdeği ve oyuncu makbuz RPC'si.

Bunların her birinde migration kaydının bulunması bütün kuralların ve UI yollarının eksiksiz olduğu anlamına gelmez; alttaki satırlarda kalan sınırlar ayrıca yazılıdır.

**Main'de olup canlı kabulü henüz tamamlanmayan önemli dilimler:**
- PR #103 karakter ilerlemesi kayıt entegrasyonu canlıya dağıtıldı: production migration `20261228200000_s02_character_progression_save_v1` sürümü `20261229113313` olarak kaydedildi; `gm-character-save` ACTIVE v1 ve JWT doğrulaması açık. Yeni standalone istemci main'de bu fonksiyonu çağırıyor. Eski açılmış HTML sürümleri için authenticated `s02_save` izni geçici olarak korunuyor; anon erişimi kapalı. Ancak statik HTML'in yayın adresi ve gerçek oyuncu oturumuyla tarayıcıdan kayıt kabulü henüz doğrulanmadı.
- PR #72 ekonomi verisi ve hesaplayıcısı salt okunur referanstır. V4 para defteri altyapısını kullanır; yeni otomatik alışveriş/başlangıç paketi/yaşam gideri akışı sağlamaz. Statik oyuncu arayüzünün yayımlanmış sürümü ayrıca doğrulanmamıştır.
- PR #89 Arbalet Uzmanı–Kurmalı istisnası main'dedir; ilgili ayrı istisna migration'ı production migration defterinde görünmediğinden canlı tamamlandı sayılmaz.

**Büyü kataloğu kanıtı:** PR #100 denetimine göre Kanguen envanteri 460 büyüdür. main'de 99 kanonik batch kaydı vardır (92 doğrulanmış, 7 inceleme bekliyor); 361 kayıt henüz kanonik batch'e alınmamıştır. Batch 011–013'teki 24 kayıt araştırma taslağıdır; birincil basılı kaynak doğrulaması tamamlanmadan kanonik sayılmaz. Büyü altyapısı ve iki şifa büyüsü canlı olsa da tüm büyü kataloğu oynanabilir değildir.


## 1. Karakter Yaratma

| Kanguen başlığı / kapsam | Durum | Denetim notu |
|---|---|---|
| 1. Seviye Ötesinde — seviye, XP, yetenek skoru artışı, uzmanlık bonusu, HP/HD ve sınıf kazanımları | CANLIDA — SUNUCU PROJEKSİYONU / KAYIT | PR #86/#103 tek sınıf ilerleme projeksiyonunu ve kayıt sözleşmesini production'a taşıdı; PR #143 tarihsel sınıf ilerleme/özellik doğrulamasını ve `combatRules.extraAttackCount` projeksiyonunu ekledi. Production migration `20261229113313`; `gm-character-save` ACTIVE v4, JWT zorunlu. A16.35.1 arayüzü sunucu Ekstra Saldırı değerini kullanır. Çoklu sınıf için kayıt RPC'si ve oyuncu level-up seçim akışı hâlâ fail-closed; eski HP/Hit Die doğrulayıcısı otorite kalır. |
| Diller — Standart Diller, Egzotik Diller | KATALOG / ARAŞTIRMA | Dil verilerinin kaynak doğruluğu ve ırk/karakter kaydında sunucu doğrulaması tamamlanmadı; yalnızca seçenek/katalog bulunması mekanik yeterlilik sağlamaz. |
| Çoklusınıf — Önkoşullar, Deneyim Puanları, HP ve HD, Uzmanlık Bonusu, Uzmanlıklar, Sınıf Özellikleri, Kutsal Yönlendirme, Extra Saldırı, Zırhsız Savunma, Büyü Yapma, Bilinen ve Hazırlanan Büyüler, Büyü Yuvaları, Ahit Büyüsü | KISMİ — PROJEKSİYON VAR, KAYIT KAPALI | PR #137'den ayrıştırılan mekanik temel PR #143 ile main'e alındı: tarihsel önkoşullar, sınıf giriş yeterlilikleri, seviye dağılımı ve yığılmayan Ekstra Saldırı projeksiyonu testli. Ancak `gm-character-save` ve PostgreSQL kayıt RPC'si istemciden gelen çoklu sınıfı hâlâ kabul etmez; Hit Die/HP, sınıf seçimlerinin kalıcı kaydı ve oyuncu level-up akışı tamamlanmadan çoklu sınıf açılmaz. |
| Adım Adım Karakterler — Irk Seç, Sınıf Seç, Seviye, HP ve HD, Uzmanlık Bonusu, Yetenek Skorları, puan satın alma, karakter tasviri, ekipman seçimi, AC, silahlar, bir araya gelme | KISMİ | Mevcut oluşturma arayüzü, 27 puanlık point-buy ve temel kayıt doğrulamaları korunuyor. Karakter ilerlemesi sunucu yazıcısı canlıda; ancak HTML yayın/gerçek oyuncu oturumuyla uçtan uca kayıt kabulü bekliyor. Irk, geçmiş, başlangıç paketi ve bütün seçimlerin 2014 kurallarına göre tek sunucu kayıt işleminde doğrulanması tamamlanmadı. |

## 2. Ekipman

| Kanguen başlığı / kapsam | Durum | Denetim notu |
|---|---|---|
| Macera Tertibatı — 178 sıradan ekipman kaydı | MAIN'DE — CANLI UI BEKLİYOR | PR #65 ve #66 ile katalog, 13 kap kaydı, taşıma hesabı ve kap içeriği doğrulaması main'de. Kap sınırı kayıt anında kontrol edilir; hacim, iç içe kap ve yük cezasının hareket/eylem üzerindeki etkisi kapsam dışı. Production veritabanında katalog migration'ı gerekmez; ancak yayımlanmış oyuncu HTML sürümünde bu katalog/arayüzün bulunduğu ayrıca doğrulanmadı. |
| Kap Kapasitesi — 13 kayıt | MAIN'DE — CANLI UI BEKLİYOR | PR #66 ile kaynakta açık pound sınırı bulunan kaplara eşya yerleştirme, ağırlık toplamı ve kayıt öncesi aşım reddi main'de. Hacim (ft³), iç içe kaplar ve genel hareket yük cezası desteklenmiyor; canlı HTML yayını ayrıca doğrulanmalı. |
| Zırh ve Kalkanlar — Zırhlar, Zırh Uzmanlığı, AC, Ağır Zırhlar, Gizlenme, Kalkan, Hafif/Orta/Ağır zırhlar, Zırh Giyme ve Çıkarma, Giyme, Çıkarma | KISMİ — TEMEL ZIRH ZAR KURALLARI CANLI | PR #63 ve ilgili zırh/attack migration'ları production'da mevcut. AC formülleri, zırh/kalkan yeterliliği ve ilgili dezavantaj yolları uygulanmış. Zırh giyme/çıkarma süreleri ve ağır zırh Kuvvet şartının gerçek hareket hızına etkisi henüz tamamlanmadı. |
| Masraflar — Yaşam Tarzı Masrafları; Yiyecek, İçecek ve Konaklama; Hizmetler; Büyü Yapma Hizmetleri | MAIN'DE — REFERANS KATALOĞU | PR #72 ile 57 kaynak hücresi, kupür takas oranı, güvenli fiyat ayrıştırma ve gösterim yardımcıları main'de. Bu PR yalnızca salt okunur referanstır; otomatik alışveriş, yaşam tarzı/hizmet tahsilatı veya başlangıç parası dağıtımı eklemez. Production UI yayını doğrulanmadı. |
| Binekler ve Araçlar — Binek Zırhı, Eyer, Araç Uzmanlığı, Kürekli Tekneler, Binekler ve Diğer Hayvanlar, Koşum Takımı ve Çekilen Araçlar, Su Araçları | KATALOG | PR #65 ile binek/araç kayıtları ve kapasite/hız bilgileri main'de. Binek yükünün otomatik toplamı, savaşta binek hareketi/kontrolü ve araç seyahati simülasyonu tamamlanmadı. |
| Başlangıç Ekipmanı — Sınıfa Göre Başlangıç Parası | KISMİ | Sınıf başlangıç parası tabloları PR #72 ile referans kataloğunda. Karakter yaratırken sınıf/geçmiş seçimine göre başlangıç ekipmanının ve paranın otomatik, sunucu otoriteli verilmesi henüz uygulanmadı. |
| Aletler — Zanaatkar Aletleri, Kılık Değiştirme Kiti, Sahtecilik Kiti, Oyun Seti, Otacılık Kiti, Müzik Enstrümanı, Rotacılık Aletleri, Zehircilik Kiti, Hırsızlık Aletleri | KATALOG | PR #65 ile eşya kayıtları ve alet/uzmanlık metadata'sı main'de. Alet kullanımına özel eylem, DC, ilgili beceri ve sonuç kuralları henüz tam mekanik olarak bağlanmadı. |
| Ticari Mallar | KATALOG | Ticari mal kayıtları PR #65'te main'e alındı. Alış/satış fiyatı, pazarlık, stok ve ledger işlemleri tam alışveriş akışına bağlanmadı. |
| Servet — Para Sistemi, Standart Takas Oranları, Hazine Satma, Silahlar/Zırhlar/Diğer Ekipmanlar, Büyülü Eşyalar, Değerli Taşlar/Mücevherler/Sanat Nesneleri | MAIN'DE — REFERANS KATALOĞU | PR #72 kupür oranları, bakır eşdeğer hesabı ve fiyat ayrıştırmayı main'e aldı. V4 currency_ops ledger para bakiyesi otoritesidir; bu PR otomatik alışveriş/satış/takas/ganimet hizmeti veya hazine değerleme işlem zincirini tamamlamaz. |
| Silahlar — Silah uzmanlığı, Cephane, Ağır, Hafif, Kurmalı, Menzil, Erişim, Özel, Fırlatma, İki El, Çok Yönlü, Doğaçlama, Gümüş Kaplı, Süvari Mızrağı, Ağ | KISMİ — TEMEL SİLAH KURALLARI CANLI | Production migration'ları PR #69, #71, #74, #77 ve #80'in Ağır/Küçük, mühimmat doğrulama-tüketimi, tutuş, iki silah bonus saldırısı ve tek sınıflı Ekstra Saldırı/Kurmalı yollarını içeriyor. PR #89 Arbalet Uzmanı istisnası production migration defterinde (`20261229154115`) mevcut. Menzilli silah normal/uzun menzili production'da (`20261229165114`) doğrulanıyor. PR #146 ve production migration'ları (`20261229190931`, `20261229190937`): ana el Fırlatma saldırısı Kuvvet/Hünerli seçimi ve yazılı normal/uzun menzil, 5/10 fit Erişim, menzilli silah ve büyü saldırılarında 5 fit yakın görünür/sersemletilmemiş düşman dezavantajı ve sahne duvarı görüşü. Açıklar: 5 fit içinde açıkça Fırlatma saldırı modu seçimi, doğaçlama/gümüş kaplı silahlar, Süvari Mızrağı/Ağ özel kuralları ve çoklu sınıf Ekstra Saldırı. |

## 3. Oyunu Oynama

| Kanguen başlığı / kapsam | Durum | Denetim notu |
|---|---|---|
| Yetenek Zarları — Tipik Zorluk Sınıfları, Çekişmeler, Pasif Zarlar, Birlikte Çalışma, Grup Zarları | KISMİ | S-02 yetenek/kurtulma zarları ve yetkili makbuzları vardır. Her eylem türünün zorluk belirleme, pasif değer, grup ve çekişme kuralları tek bir GM karar/zar zincirinde tamamlanmış değil. |
| Yetenek Skorları ve Bonuslar | KISMİ | Temel yetenek skorları ve değiştiriciler karakterlerde saklanır; tüm özellik artışı, geçici etki ve sınır kuralları bütün motorlara bağlanmalı. |
| Avantaj ve Dezavantaj | KISMİ | S-02 d20 kipleri avantaj/dezavantajı destekler; birden fazla aynı kaynağın birikmemesi ve karşıt kaynakların birbirini götürmesi saldırı/inişiyatifte bazı kurallarla uygulanmıştır. Bütün oyun zarlarında kaynakların tek bir çözümleyicide birleştirilmesi gerekir. |
| Büyü Yapma — Kullanma Süresi, Bonus Eylem, Reaksiyon, Uzun Kullanım Süresi, Menzil, Bileşenler, Süre, Anlık, Konsantrasyon, Hedefler, Etki Alanları, Büyülü Etkileri Birleştirme, Büyünün Dokusu | KISMİ — ÇEKİRDEK SAHİP/MAKBUZ YOLLARI CANLI | V5 atomik büyü sahibi, S-02 büyü saldırı makbuzları, konsantrasyon yaşam döngüsü ve Cure Wounds/Healing Word oyuncu makbuzları production migration'ları ve aktif Runtime/Combat Owner ile mevcut. PR #146 ile menzilli büyü saldırılarında 5 fit yakın görünür düşman dezavantajı üretimde aktif. main'de 460 kaydın 99'u kanonik batch'te (92 doğrulanmış, 7 inceleme bekliyor); 361 kayıt batch dışında. Bütün büyülerin doğrulanmış tarifi, erişim yolu, bileşen/odak tüketimi, hedef/alan, süre ve handler'ı canlı Combat Owner'a bağlı değil. |
| Durumlar | KISMİ | V5 effect/condition altyapısı ve ölüm/iyileşme etkileşimi mevcut. Bütün 2014 durumlarının kaynaklı etkileri, avantaj/dezavantajları, hareket kısıtları, süre/stack kuralları ve tüm resolver girişleri henüz tek uçtan uca zincirde doğrulanmadı. |
| Düşme | EKSİK | Düşme mesafesi, hasar ve prone etkisinin ortak hareket/hasar motoruna tam entegrasyonu kanıtlanmış değil. |
| Yiyecek ve İçecek — Yiyecek, İçecek | KATALOG | Ekipman/masraf verisi mevcut; açlık, susuzluk ve tüketimle ilgili kampanya kural çözümü ayrıca tanımlanmadı. |
| Nasıl Oynanır — Oyun Zarı, D20, Özel Geneli Yener, Maceralar, Maceranın 3 Sütunu, Büyünün Harikaları | KISMİ | Zar ve temel oyun UI akışları var; doğal 1/20 istisnaları ilgili zar türü bazında test edilmeli. Üç macera sütunu anlatı tasarımıdır, mekanik kural olarak zorlanmamalı. |
| Nesnelerle Etkileşim | EKSİK | Tur başına ücretsiz nesne etkileşimi, ikinci etkileşimin eylem gereksinimi ve özel nesne kuralları genel oyun motoruna bağlı değil. |
| Uzmanlık Bonusu | KISMİ | Seviye-temelli temel değer ve bazı saldırı/kontrol yolları mevcut. Yeterlilik, uzmanlık, yarım uzmanlık, araç ve sınıf kaynaklarının tüm zar türlerinde tutarlı çözümü gerekir. |
| Dinlenme — Kısa Dinlenme, Uzun Dinlenme | KISMİ | Kaynak yenileme altyapısı var; tüm sınıf özellikleri, büyü yuvaları, hit dice, ölüm ve durum yenilemesi 2014 dinlenme kurallarıyla birlikte doğrulanmalı. |
| Kurtulma Zarları | KISMİ | S-02 yetkili saving throw zinciri vardır; her yetenek/bonus, DC ve avantaj kaynağının tüm karakter özelliklerinden doğru toplanması test edilmelidir. |
| Beceriler — Alternatif: Farklı Yeteneklerle Beceriler | KISMİ | Beceri verileri ve bazı S-02 yetenek kontrolleri var; bütün 18 becerinin ilgili yetenek/uzmanlık ve GM tarafından izin verilen alternatif yetenek eşlemesi tamamlanmalı. |
| Boğulma | EKSİK | Nefes tutma, boğulma süresi ve 0 HP geçişi oyunun zaman/hasar motoruna bağlı değil. |
| Her Yeteneği Kullanma — Kuvvet, Çeviklik, Dayanıklılık, Zeka, Akıl, Karizma ve alt becerileri; Saldırı/Hasar, AC, HP, Öncelik, Büyü Yapma Yeteneği | KISMİ | Bazı ana yetenek ve saldırı/savunma yolları mevcuttur. Kaynağın her alt beceri ve kullanımının ilgili motor girişinde doğru bonus, uzmanlık ve durumlarla çözülmesi gerekir. |
| Kaldırma ve Taşıma — Taşıma Kapasitesi, İtme/Çekme/Kaldırma, Boy ve Kuvvet, Alternatif: Yük | KISMİ | Standart taşıma kapasitesi, boy çarpanı ve itme/çekme/kaldırma hesapları vardır; aşırı yükün hareket ve eylem zarlarına etkisi standart kural/isteğe bağlı variant ayrımıyla uygulanmalı. |
| Görüş ve Işık — Kör Görüş, Gece Görüşü, Saf Görüş | KISMİ | Menzilli saldırıların 5 fit yakın tehdit denetimi, harita duvarları ve desteklenen sahne engelleri üzerinden temel görüş hattı kullanır; kör düşmanlar tehdit sayılmaz. Işık seviyeleri, karanlık görüşü/kör görüş/saf görüş mesafeleri, görünmezlik ve tam algı kiplerinin ortak görünürlük motoruna bağlanması hâlâ eksik. |

## 4. Savaş

| Kanguen başlığı / kapsam | Durum | Denetim notu |
|---|---|---|
| Savaşta Eylemler — Saldırı, Büyü Yapma, Depar, Ayrılma, Kaçınma, Yardım, Gizlenme, Hazırla, Arama, Nesne Kullanma | KISMİ | Ana/bonus eylem ekonomisi ve sunucu hareket sahibi mevcut. PR #155 ile Fırsat Saldırısı penceresi, GM saldırı/geçiş seçimi, atomik reaksiyon tüketimi ve hareketi sürdürme canlıya alındı; Kurnaz Eylem Atıl/Çekil backend'i mevcuttur. Gizlenme için gözlemci bazlı görüş/örtü ve Gizlilik sahibi, Hazırla tetikleyicisi ve genel nesne etkileşimi kuralları açık. |
| Siper | EKSİK | Yarım/üç çeyrek/tam siperin saldırı ve kurtulma zarı hedef AC/Dex etkisi sahne/harita ve saldırı hesaplarına bağlı değil. |
| Hasar ve İyileşme — HP, Hasar Zarları, Kritik Vuruşlar, Hasar Tipleri, Hasar Direnci ve Zayıflık, İyileşme, 0 HP'ye Düşme, Anında Ölüm, Bilinçsiz Kalma, Ölüm Kurtulma Zarları, Stabilize, Yaratıklar ve Ölüm, Bayıltma, Geçici HP | KISMİ — BAZI UÇTAN UCA YOLLAR CANLI | Canlıda S-02 saldırı makbuzu/V5 Combat Owner, ölüm kurtulma, Savaşçı İkinci Rüzgâr, Paladin Kutsal Dokunuş, Barbar Öfkesi hasar azaltımı ve Cure Wounds/Healing Word iyileştirmesi için migration/owner yolları mevcut. Eksikler: tüm hasar türleri için direnç/bağışıklık/zayıflık, genel temporary HP, stabilize ve anında ölüm, tüm kaynaklardan HP değişiminin birleşik kabulü ve her durum etkileşimi. |
| Saldırı Yapma — Saldırı Zarları, Zar Bonusları, Yetenek Bonusu, Uzmanlık Bonusu, 1 ya da 20, Görünmez Saldırganlar/Hedefler, Menzilli Saldırılar, Yakın Dövüş Saldırıları, Fırsat Saldırıları, Çift Silahlı Dövüşme, Yakalama, Bir Varlığı İtme | KISMİ | S-02 saldırı makbuzu ve Combat Owner hasar uygulaması canlı. PR #145 ve migration `20261229184107`, Düzenbazın uygun isabette Gizli Saldırıyı saklamasını destekler. PR #146 ile menzilli/Fırlatma/Erişim ve yakın düşman dezavantajı canlı. PR #155 ve üretim migration'ı `20261230115018`, hareket çıkışında Fırsat Saldırısı penceresi, GM kararı, saldırı/hasar ve reaksiyon tüketimini bağladı. Açıklar: 5 fit içinde Fırlatmanın açık mod seçimi, Grapple/Shove ve tam görme/görünmezlik/siper etkileşimleri. |
| Binekli Savaş — Binme ve İnme, Bineği Kontrol Etme | KATALOG | Binek/eyer katalog verisi vardır; savaş sırasında bineğin ayrı inisiyatifi, hareketi, kontrol edilen binek eylemleri ve düşme kuralları tamamlanmadı. |
| Hareket ve Konumlanma — Hareketi Bölme, Saldırılar Arasında Hareket, Farklı Hızlar, Zorlu Arazi, Yerde Olma, Diğer Varlıkların Çevresinden Geçme, Uçarak Hareket, Varlık Boyu, Alan, Daha Küçük Alana Sıkışma | KISMİ — IZGARA, FIRSAT SALDIRISI, ZORLU ARAZİ VE SÜRÜNME | Oyuncu kimliğine bağlı ızgara hareketi, tur bütçesi, çapraz kare maliyeti, engel/footprint kontrolü ve Kurnaz Eylem Atıl/Çekil canlı. PR #155 ile Fırsat Saldırısı hareketi kesip reaksiyon penceresi açıyor. Bu dilim zorlu arazi ve Yere Serilmiş durumda sürünme maliyetini sunucu hesaplamasına ve GM harita işaretlerine bağlıyor. Açıklar: ayağa kalkmak için yarım hareket harcama, tırmanma/yüzme/uçma hızları, düşey hareket, dost/düşman alanından geçiş boyut istisnaları ve sıkışma. |
| Savaş Düzeni — Sürpriz, Öncelik, Senin Sıran, Bonus Eylemler, Sıranda Diğer Faaliyetler, Reaksiyon | KISMİ | Girişim, sıra ilerletme, temel ana/bonus eylem ve bazı sınıf kaynakları canlı. Surprise, genel reaksiyon tetikleyicileri ve tüm sınıf/özellik eylemlerinin ortak tur ekonomisine bağlanması tamamlanmadı. |
| Sualtı Savaşı | EKSİK | Sualtı yakın dövüş/menzilli saldırı kısıtları ve yüzme hareketi saldırı motorunda yok. |

## 5. Maceracılık

| Kanguen başlığı / kapsam | Durum | Denetim notu |
|---|---|---|
| Tırmanma, Yüzme ve Sürünme | EKSİK | Hız maliyeti, beceri kontrolü, tutunma/boğulma ve hareket eylemi etkileri ortak hareket motorunda tamamlanmadı. |
| Zorlu Arazi | KISMİ | Harita/sahne üzerinde arazi verisi tutulabilir; her kare/alan için hareket maliyetinin 2014 kurallarıyla hesaplanması gerekir. |
| Zıplama — Uzun Atlama, Yüksek Atlama | EKSİK | Kuvvet, koşu mesafesi, yükseklik/engel ve hareket bütçesiyle bağlı otomatik hesap bulunmuyor. |
| Seyahat Temposu — Zoraki Yürüyüş, Binekler ve Araçlar, Seyahat Temposu tablosu | KATALOG | Binek ve araç kayıtları mevcuttur; günlük yol/tempo, zoraki yürüyüş ve yorgunluk kazanımı henüz seyahat motoruna bağlı değil. |

## Ayrı Kanguen menü katalogları

Quick Reference'ın beş kural bölümüne ek olarak Kanguen ana sayfasında **Sınıflar, Büyüler, Irklar, Karakter Kağıtları, Eşyalar, Geçmişler, Durumlar ve Hünerler** ayrı kataloglardır. Bunlar kural kapsamını destekleyen veri kaynaklarıdır; Quick Reference metinlerinden ayrı sürümlenmeli ve 2014 kaynak etiketi korunmalıdır. Ek kitap/PDF çevirileri PHB 2014 çekirdek kapsamına otomatik olarak katılmamalıdır.

## Kabul ve sürümleme ilkeleri

1. Bir kural ancak kaynak başlığı, kanonik veri alanları, uygulandığı üretim girişleri ve regresyon testi birlikte tanımlandığında tamamlandı sayılır.
2. Zar sonucu, saldırı/hasar, kaynak tüketimi, eylem ekonomisi, HP/durum/hareket gibi sonuçlar istemci beyanından değil yetkili sunucu girdilerinden hesaplanmalıdır.
3. Aynı kural karakter sayfası, S-02 makbuzu, V5 Combat Owner, anlatı bağlamı ve standalone HTML'de çelişmemelidir. Kaynak modül ile standalone'a gömülü modül için eşitlik testi tutulmalıdır.
4. Kural güncellemesi mevcut kampanya/oda/karakter kayıtlarına özel yama olmamalı; tüm odalarda ve kampanyalarda geçerli olmalıdır.
5. Ana dala merge, izole CI kabulü ve mümkünse üretimde kontrollü doğrulama birbirinden ayrı kanıt seviyeleridir. İzole CI başarısı canlı dağıtım yapıldığı anlamına gelmez.
6. Büyük kapsamlar küçük dikey dilimlere ayrılmalı; her PR yalnızca kendi kurallarının kabul testleriyle tamamlanmalıdır.

## Öncelikli uygulama sırası

1. **Karakter ilerlemesi canlı kabulünü tamamlamak:** Yayınlanmış standalone HTML'i gerçek oyuncu oturumuyla doğrula; ardından HP/Hit Die parity, çoklu sınıf kayıt desteği ve sınıf kaynak/feature yazımlarını tamamla.
2. **Ekipman ve silah açıkları:** 5 fit içinde Fırlatma saldırı modunun açıkça seçilmesi; doğaçlama/gümüş kaplı silahlar, Süvari Mızrağı ve Ağ özel kuralları; zırh giyme/çıkarma ve ağır zırh hareket cezası.
3. **Ekonomi ve başlangıç ekipmanı:** Salt okunur referansı koruyarak gerçek başlangıç paketi, para ve envanter işlemlerini tek atomik V4 ledger bundle'a bağlama; alış/satış/hizmet ödemelerini tamamlamak.
4. **Yetenek ve yeterlilik:** 18 beceri, ability check/save bonusları, expertise/half proficiency, passive/group/contest ve avantaj-dezavantaj kaynaklarının ortak çözümü.
5. **Eylem, hareket ve konum:** Hazırla, nesne etkileşimi, Kurnaz Eylem Gizlen, ayağa kalkma, farklı hız türleri, tırmanma/yüzme/uçuş, zorlu arazi/sürünme (ilk dilim), yaratık alanı/boyut geçişleri, squeezing, grapple/shove, siper ve binekli savaş.
6. **Hasar, HP, durum ve dinlenme:** Direnç/bağışıklık/zayıflık, temporary HP, stabilize/anında ölüm, genel durum etkileri ve tüm kaynak yenileme/uzun-kısa dinlenme kuralları.
7. **Büyü kataloğunu ve handler'ları tamamlamak:** 460 kaydın erişim/tarif/etki/otomasyon kapsamını kanonikleştirmek; kalan büyüleri tipli resolver/Combat Owner handler'larına bağlamak. Sadece katalog veya araştırma batch'i tamamlanma sayılmaz.
8. **Maceracılık:** Düşme, zıplama, tırmanma, yüzme, boğulma, ışık/görüş, seyahat temposu, zoraki yürüyüş, yorgunluk ve araç/binek seyahati.


**Tamamlanma ölçütü:** Beş ana menüdeki her satır DOĞRULANDI veya kullanıcı tarafından açıkça kapsam dışı olarak işaretlenmiş olmalıdır. KISMİ, KATALOG ve EKSİK durumları tamamlanmış kabul edilmez.
