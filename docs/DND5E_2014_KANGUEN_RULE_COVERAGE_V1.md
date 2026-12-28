# D&D 5e 2014 — Kanguen Kural Kapsam Denetimi

**Durum tarihi:** 28 Aralık 2026  
**Kural sürümü:** D&D 5e 2014 (PHB 2014); 2024 kural metinleri bu denetime dahil değildir.  
**Ana kaynak:** [5eTürkçe / Kanguen — Quick Reference](https://kanguen.github.io/quickreference.html#quickreference,0)  
**Kaynak veri:** [quickreference.json](https://github.com/kanguen/kanguen.github.io/blob/master/data/quickreference.json)  
**Kaynak blob SHA:** `584120bf97003eccf2f4bf5a515a34873b3b87f0`

Bu dosya Kanguen sol menüsündeki beş kural bölümünün eksiksiz kapsam listesidir. Başlık adları ve kaynak tablo/başlık varlığı izleme amacıyla tutulur; Kanguen'in çevrilmiş açıklama paragrafları burada kopyalanmaz. Her kuralın kodda bulunması tek başına tamamlandığı anlamına gelmez: üretim yoluna bağlı olması ve regresyon/entegrasyon kabul testinden geçmesi gerekir.

## Durum etiketleri

- **DOĞRULANDI:** Ana dala alınmış, ilgili kural yolu için test kanıtı bulunan uygulama.
- **KISMİ:** Yardımcı fonksiyon, UI veya sınırlı bir zar/işlem yolu var; bütün ilgili oyun akışlarına bağlanmış değil.
- **KATALOG:** Kaynak verisi/arayüzde kayıt olarak var; kural sonucu henüz otomatik uygulanmıyor.
- **EKSİK:** Üretim kural zincirinde uygulama ve kabul testi bulunmuyor.
- **CANLI DOĞRULANMADI:** Kod ve izole CI kanıtı var; canlı Supabase/oda/karakter verisinde çalıştığı iddia edilmiyor.

## 1. Karakter Yaratma

| Kanguen başlığı / kapsam | Durum | Denetim notu |
|---|---|---|
| 1. Seviye Ötesinde — seviye, XP, yetenek skoru artışı, uzmanlık bonusu, HP/HD ve sınıf kazanımları | KISMİ | Karakter seviyesi, HP/HD ve sınıf alanları mevcut. Her seviye yükselişinin 2014 ilerleme tablosuna göre otomatik ve atomik çözümü bütün sınıflar için kabul edilmedi. |
| Diller — Standart Diller, Egzotik Diller | KATALOG | Irk/karakter seçenekleriyle taşınan dil kayıtlarının kaynak doğruluğu ve mekanik etkisi ayrıca doğrulanmalı. |
| Çoklusınıf — Önkoşullar, Deneyim Puanları, HP ve HD, Uzmanlık Bonusu, Uzmanlıklar, Sınıf Özellikleri, Kutsal Yönlendirme, Extra Saldırı, Zırhsız Savunma, Büyü Yapma, Bilinen ve Hazırlanan Büyüler, Büyü Yuvaları, Ahit Büyüsü | EKSİK | Önkoşul, seviye dağılımı, HD/HP, uzmanlık ve çoklu sınıf büyü yuvası hesabı tek bir doğrulanmış karakter ilerleme motorunda tamamlanmış değil. |
| Adım Adım Karakterler — Irk Seç, Sınıf Seç, Seviye, HP ve HD, Uzmanlık Bonusu, Yetenek Skorları, puan satın alma, karakter tasviri, ekipman seçimi, AC, silahlar, bir araya gelme | KISMİ | Karakter oluşturma UI'si ve mevcut karakter kayıt akışı var. Irk/sınıf/geçmiş özelliklerinin tümü sunucu tarafı kural doğrulamasıyla bağlanmış değil. 27 puanlık point-buy ve karakter kaydı regresyonları korunmalı. |

## 2. Ekipman

| Kanguen başlığı / kapsam | Durum | Denetim notu |
|---|---|---|
| Macera Tertibatı — 108 satırlı ekipman tablosu | DOĞRULANDI | 178 sıradan ekipman kaydıyla normalize edilmiş katalog, mevcut ana daldadır. Katalog kaydı, eşyanın bütün kullanım kurallarının otomatikleştirildiği anlamına gelmez. |
| Kap Kapasitesi — 13 kayıt | KISMİ | Kap ağırlık sınırları ve envanter içeriği doğrulaması uygulanmıştır. Hacim, bilinmeyen kaynak verisi için uydurulmamalı; bazı yerleştirme ilişkileri ve bakiye/para taşıma davranışı ayrı kapsamdadır. |
| Zırh ve Kalkanlar — Zırhlar, Zırh Uzmanlığı, AC, Ağır Zırhlar, Gizlenme, Kalkan, Hafif/Orta/Ağır zırhlar, Zırh Giyme ve Çıkarma, Giyme, Çıkarma | KISMİ | AC hesaplama, orta zırhta negatif Çeviklik, zırh/kalkan uzmanlığı ayrımı, uzman olunmayan zırh cezası, büyü engeli, gizlenme dezavantajı ve Mithral istisnası uygulanmıştır. Zırh giyme/çıkarma süresi ve ağır zırh Kuvvet şartının gerçek hareket hızına etkisi tam oyun akışında ayrıca doğrulanmalı. |
| Masraflar — Yaşam Tarzı Masrafları; Yiyecek, İçecek ve Konaklama; Hizmetler; Büyü Yapma Hizmetleri | KATALOG | Kanguen ekonomi tabloları salt okunur referans/katalog olarak eklenmektedir. Harcama, satın alma, yaşam tarzı ve hizmet ödemelerinin V4 currency ledger ile atomik bağlantısı ayrı kabul gerektirir. |
| Binekler ve Araçlar — Binek Zırhı, Eyer, Araç Uzmanlığı, Kürekli Tekneler, Binekler ve Diğer Hayvanlar, Koşum Takımı ve Çekilen Araçlar, Su Araçları | KATALOG | Binek/araç kayıtları ve kapasite bilgileri katalogda bulunur. Bineğe yük atama toplamı, binek hızı, araç seyahati ve araç kullanımı tam simüle edilmez. |
| Başlangıç Ekipmanı — Sınıfa Göre Başlangıç Parası | KATALOG | Sınıf başlangıç parası kaynak verisi olarak bulunur; karakter yaratma sırasında seçilen başlangıç ekipmanının ve paranın tüm sınıf/geçmiş kombinasyonları için otomatik verilmesi ayrıca doğrulanmalı. |
| Aletler — Zanaatkar Aletleri, Kılık Değiştirme Kiti, Sahtecilik Kiti, Oyun Seti, Otacılık Kiti, Müzik Enstrümanı, Rotacılık Aletleri, Zehircilik Kiti, Hırsızlık Aletleri | KATALOG | Alet türü ve ilgili beceri/uzmanlık verileri envanterde tutulabilir; alet kullanımına özel eylem, DC ve sonuç kuralları ayrı iş kalemi. |
| Ticari Mallar | KATALOG | 2014 ticari mal tablosu katalog verisi olarak bulunur; alış/satış fiyatı ve ekonomi ledger işlemleri ayrıca test edilmeli. |
| Servet — Para Sistemi, Standart Takas Oranları, Hazine Satma, Silahlar/Zırhlar/Diğer Ekipmanlar, Büyülü Eşyalar, Değerli Taşlar/Mücevherler/Sanat Nesneleri | KISMİ | Para birimi ağırlığı ve kupür değerleme yardımcıları/ekonomi referansı vardır. Gerçek bakiye değişimi istemci tarafından doğrudan yapılamaz; satın alma, satış, takas ve ganimet V4 ledger üzerinden atomik olmalıdır. |
| Silahlar — 41 satırlı Silahlar tablosu, Silah Uzmanlığı, Silah Özellikleri, Cephane, Beceri, Ağır, Hafif, Kurmalı, Menzil, Erişim, Özel, Fırlatma, Çift El, Değişken, Doğaçlama Silahlar, Gümüş Kaplı Silahlar, Süvari Mızrağı, Ağ | KISMİ | Ağır silah/Küçük boy dezavantajı, uyumlu cephane ve atomik mühimmat tüketimi ana daldadır. S-02 iki-el/çok-yönlü tutuşu ile Düello istisnasını doğrular. Çift silah dövüşü uygun iki silah, Çift Kuşanan istisnası, bonus eylem ve İki Silahla Dövüş stili hasarını Combat Owner'a bağlar. Ekstra Saldırı, 2014 tek sınıf ilerlemesinde Fighter 5/11/20 (2/3/4 saldırı), Barbar/Keşiş/Paladin/Korucu 5, Yiğitlik Koleji Ozanı 6 ve Bıçak Ahdi Sehhar + Thirsting Blade için uygulanır; çoklu sınıf ilerlemesi henüz desteklenmez. Kurmalı sınırı aynı silahı bir Saldır eyleminde birden fazla kez kullanmayı engeller. Ekstra Saldırı/Loading için bu dalın CI kabulü gereklidir; canlı veritabanında doğrulanmış sayılmaz. Erişim, fırlatma, menzilli saldırı dezavantajı, özel/doğaçlama/gümüş kaplı silahlar ve süvari mızrağı/ağ istisnaları tamamlanmamıştır. |

## 3. Oyunu Oynama

| Kanguen başlığı / kapsam | Durum | Denetim notu |
|---|---|---|
| Yetenek Zarları — Tipik Zorluk Sınıfları, Çekişmeler, Pasif Zarlar, Birlikte Çalışma, Grup Zarları | KISMİ | S-02 yetenek/kurtulma zarları ve yetkili makbuzları vardır. Her eylem türünün zorluk belirleme, pasif değer, grup ve çekişme kuralları tek bir GM karar/zar zincirinde tamamlanmış değil. |
| Yetenek Skorları ve Bonuslar | KISMİ | Temel yetenek skorları ve değiştiriciler karakterlerde saklanır; tüm özellik artışı, geçici etki ve sınır kuralları bütün motorlara bağlanmalı. |
| Avantaj ve Dezavantaj | KISMİ | S-02 d20 kipleri avantaj/dezavantajı destekler; birden fazla aynı kaynağın birikmemesi ve karşıt kaynakların birbirini götürmesi saldırı/inişiyatifte bazı kurallarla uygulanmıştır. Bütün oyun zarlarında kaynakların tek bir çözümleyicide birleştirilmesi gerekir. |
| Büyü Yapma — Kullanma Süresi, Bonus Eylem, Reaksiyon, Uzun Kullanım Süresi, Menzil, Bileşenler, Süre, Anlık, Konsantrasyon, Hedefler, Etki Alanları, Büyülü Etkileri Birleştirme, Büyünün Dokusu | KISMİ | 2014 büyü kataloğu ve V5 Spell Engine altyapısı vardır. Eylem ekonomisi, yuva tüketimi, menzil/hedef/alan, bileşen/odak, konsantrasyon ve etki süresi tüm büyüler ve canlı Combat Owner akışında uçtan uca doğrulanmalı. |
| Durumlar | KISMİ | Bazı durum/effect altyapıları ve metinsel durum kayıtları vardır; tüm 2014 durumlarının mekanik etkileri, süreleri, birikimi ve kaldırılması test edilmelidir. |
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
| Görüş ve Işık — Kör Görüş, Gece Görüşü, Saf Görüş | EKSİK | Görüş modları, ışık seviyeleri ve saldırı/algı sonuçlarına etkileri ortak hedef görünürlüğü motorunda doğrulanmadı. |

## 4. Savaş

| Kanguen başlığı / kapsam | Durum | Denetim notu |
|---|---|---|
| Savaşta Eylemler — Saldırı, Büyü Yapma, Depar, Ayrılma, Kaçınma, Yardım, Gizlenme, Hazırla, Arama, Nesne Kullanma | KISMİ | Eylem adları ve bazı savaş eylemleri motor/UI'da mevcut. Eylem, bonus eylem, reaksiyon, hazırlama tetikleyicisi ve tur başına kullanım sınırları tek otoriter eylem ekonomisinde tamamlanmalı. |
| Siper | EKSİK | Yarım/üç çeyrek/tam siperin saldırı ve kurtulma zarı hedef AC/Dex etkisi sahne/harita ve saldırı hesaplarına bağlı değil. |
| Hasar ve İyileşme — HP, Hasar Zarları, Kritik Vuruşlar, Hasar Tipleri, Hasar Direnci ve Zayıflık, İyileşme, 0 HP'ye Düşme, Anında Ölüm, Bilinçsiz Kalma, Ölüm Kurtulma Zarları, Stabilize, Yaratıklar ve Ölüm, Bayıltma, Geçici HP | KISMİ | Bazı saldırı makbuzları kritik hasar zarlarını ikiye katlar; hasar türleri makbuzda taşınır. Ölüm kurtulma zarları ayrı 2014 motoru/testiyle vardır. Direnç/zayıflık, temp HP, stabilize, anında ölüm, iyileştirme ve V5 Combat Owner üzerinden gerçek HP değişikliği tek uçtan uca kabul zincirinde ayrıca doğrulanmalı. |
| Saldırı Yapma — Saldırı Zarları, Zar Bonusları, Yetenek Bonusu, Uzmanlık Bonusu, 1 ya da 20, Görünmez Saldırganlar/Hedefler, Menzilli Saldırılar, Yakın Dövüş Saldırıları, Fırsat Saldırıları, Çift Silahlı Dövüşme, Yakalama, Bir Varlığı İtme | KISMİ | S-02 server-side saldırı makbuzu temel saldırı/hasar zarını üretir. Görünürlük, menzil, yakın düşman, fırsat saldırısı, grapple/shove ve iki silah/bonus eylem ayrıntıları tam değil. |
| Binekli Savaş — Binme ve İnme, Bineği Kontrol Etme | KATALOG | Binek/eyer katalog verisi vardır; savaş sırasında bineğin ayrı inisiyatifi, hareketi, kontrol edilen binek eylemleri ve düşme kuralları tamamlanmadı. |
| Hareket ve Konumlanma — Hareketi Bölme, Saldırılar Arasında Hareket, Farklı Hızlar, Zorlu Arazi, Yerde Olma, Diğer Varlıkların Çevresinden Geçme, Uçarak Hareket, Varlık Boyu, Alan, Daha Küçük Alana Sıkışma | KISMİ | Harita/sahne ve hareket verileri var; hız, zor arazi, prone, uçuş, squeezing, reach ve fırsat saldırısı tetikleme tüm motorlara bağlı değil. |
| Savaş Düzeni — Sürpriz, Öncelik, Senin Sıran, Bonus Eylemler, Sıranda Diğer Faaliyetler, Reaksiyon | KISMİ | S-02 girişim makbuzları ve V5 karma PC/NPC girişim/turn-state altyapısı test edilmiştir. Tur ekonomisi, surprise, reaksiyon tetikleyicileri ve tüm bonus eylemler uçtan uca tamamlanmalı. |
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

1. Ekonomi referansı ve kupür hesabı — PR #72.
2. Silah özelliklerinin geri kalanı: Reach, Thrown, menzilli saldırı dezavantajı, özel/improvised/silvered silahlar; çoklu sınıf Ekstra Saldırı ilerlemesi.
3. Zırh giyme/çıkarma süresi ve ağır zırh Kuvvet şartının hareket hızı zinciri.
4. Grapple, shove, opportunity attack, cover, movement, mounted combat ve turn action economy.
5. HP/hasar/direnç/iyileştirme/temporary HP/death save uçtan uca Combat Owner kabulü.
6. Dinlenme, büyü eylem ekonomisi/konsantrasyon, ability checks/skills/passive/group checks ve durumların tam etkileri.
7. Maceracılık hareketi: tırmanma, yüzme, zıplama, seyahat temposu, zoraki yürüyüş, yorgunluk.

**Tamamlanma ölçütü:** Beş ana menüdeki her satır DOĞRULANDI veya kullanıcı tarafından açıkça kapsam dışı olarak işaretlenmiş olmalıdır. KISMİ, KATALOG ve EKSİK durumları tamamlanmış kabul edilmez.
