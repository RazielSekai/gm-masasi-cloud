# D&D 5e 2014 — Sınıf Mekanikleri Kabul Matrisi

**Denetim tarihi:** 29 Aralık 2026  
**Ana dal denetim tabanı:** `b33d3abc2364582bcc1b518e8cb9225178077fdf`  
**İlerleme motoru:** PR #86 ana dala alındı; `gm-character-save` Edge Function üzerinden S-02 karakter kaydına bağlandı. Tek sınıf kayıt desteklenir; çoklu sınıf yazımı eski V4 doğrulayıcı genişletilene kadar kapalıdır.

Bu belge, bir sınıf özelliğinin katalogda veya arayüzde görünmesini tamamlanmış mekanik saymaz. Durum; kayıt doğrulaması, kullanım izni, kaynak/aksiyon tüketimi ve savaş sonucuna etkisi ayrı ayrı değerlendirilerek verilir.

## Durum anahtarı

- **Katalog:** 2014 kural metni ve seviye bilgisi mevcut.
- **Projeksiyon / kayıt:** Kanguen tabanlı motor sunucu tarafında sınıf ilerlemesini hesaplar; `classProgressionV1` ve `classResources` S-02 kayıt transaction'ında saklanır. Bu kayıt, savaşta sınıf özelliğinin tüketilip etkisinin uygulandığını tek başına kanıtlamaz.
- **UI → GM:** Ana arayüz oyuncuya bir özellik komutu/prompt'u sunuyor. Bu, sunucuda kaynak tüketildiğini veya etkinin uygulandığını kanıtlamaz.
- **S-02 sunucu:** Sunucu tarafı izin/receipt/aksiyon-kaynağı kontrolü var.
- **Savaş etkisi:** Özellik sonucu HP, hasar, durum, hareket veya savaş eylem ekonomisine otoritatif olarak uygulanıyor.

## Sınıf bazında mevcut durum

| Sınıf | #86 motorunun hesapladığı | Ana arayüzdeki özellik komutları | Ana dalda kanıtlanmış sunucu uygulaması | Kabul için kalan temel iş |
|---|---|---|---|---|
| Barbar | Öfke kullanımı/hasar bonusu ve Zırhsız Savunma formülü | **Öfke** düğmesi; seviyeye göre kullanım, hasar ve aktif durum | **Öfke (2014)**: S-02 start/end receipt; imzalı Runtime → Combat Owner; bonus eylem + uzun dinlenme kullanım havuzu + aktif durum tek transaction; ağır zırh fayda istisnası; Kuvvet kontrol/kurtarma avantajı; Kuvvet tabanlı yakın dövüş hasar bonusu; ezici/delici/kesici direnç; konsantrasyon sonlandırma; 1 dakika/10 tur, bayılma ve 15. seviye Kalıcı Öfke bitiş kuralları; idempotency + event/outbox | Reaksiyon saldırılarındaki Öfke/Gizli Saldırı etkileşimleri; henüz canlıya dağıtılmadı |
| Ozan | Ozan Esini kullanım sayısı ve zar türü | Ozan Esini | Ozan Esini hedef receipt'i ve sunucu kaynak tüketimi doğrulanmadı | Hedef, menzil, zar ekleme, kullanım ve dinlenme yenilemesi |
| Rahip | Rahip/Paladin ortak İlahi Kanal kullanım sayısı; kullanımlar yığılmaz | İlahi Kanal | Alan özelliğine göre sunucu handler'ı doğrulanmadı | Alan seçimi, her Kanal seçeneğinin hedef/zar/etki kuralları ve ortak havuz tüketimi |
| Druid | Vahşi Biçim sayısı, CR sınırı ve uçuş seviyesi | Vahşi Biçim; Doğal Yenilenme (Doğa Bilgesi) | Yaratık biçimine geçişi ve stat bloğu dönüşümünü yapan sunucu akışı doğrulanmadı | Uygun yaratık kataloğu, biçim HP'si/istatistikleri, süre, konsantrasyon ve dönüş/yenileme |
| Savaşçı | İkinci Rüzgâr, Eylem Patlaması, Yılmaz ve Savaş Ustası zar havuzu | İkinci Rüzgâr, Eylem Patlaması | **İkinci Rüzgâr**: S-02 makbuzu + Combat Owner, d10 + Savaşçı seviyesi, bonus eylem/kaynak/HP tek transaction, kısa/uzun dinlenme yenilemesi; **Ekstra Saldırı** ve Doldurma kısıtları da S-02'de | Eylem Patlaması ek eylem bütçesi; Yılmaz kurtulma yeniden atışı; Savaş Ustası manevraları |
| Keşiş | İçsel Enerji havuzu, Dövüş Sanatları zarı, Zırhsız Savunma ve hareket artışı | Darbe Yağmuru, Savunmaya Geç, Rüzgâr Adımı | Bu özelliklerin İçsel Enerji tüketimi ve etkileri S-02'de doğrulanmadı | Tur/bonus eylem kapıları, kaynak tüketimi, silahsız saldırılar ve durum/konum etkileri |
| Paladin | Kutsal Dokunuş havuzu ve İlahi Sezgi kullanımı | Kutsal Dokunuş, İlahi Sezgi, İlahi Vuruş | **Kutsal Dokunuş (iyileştirme)**: S-02 makbuzu, 5 fit sahne-ızgarası menzil doğrulaması, Combat Owner menzil tekrar kontrolü, HP + havuz + ana eylem atomik uygulaması ve uzun dinlenme yenilemesi; **Ekstra Saldırı** da S-02'de | Zehir/hastalık temizleme kolu, savaş dışı kullanım, harita engelleri/duvarlar üzerinden dokunma erişimi ve İlahi Vuruş'un isabet sonrası yuva tüketimi/hasarı |
| Kolcu | Büyü erişimi/yuva projeksiyonu | `activeClassActions` içinde sınıfa özel bir Kolcu eylemi yok | **Ekstra Saldırı** S-02'de; Kolcu alt sınıf/özellik etkileri doğrulanmadı | Avcı/Canavar Avcısı ve diğer alt sınıf özellikleri; işaret/iz sürme ve seviye kaynakları |
| Düzenbaz | Gizli Saldırı zarı ve uygunluk koşulları | Gizli Saldırı; **Kurnaz Eylem kartı, Atıl/Çekil/Gizlen bonus eylem seçenekleriyle ana sınıf özellikleri panelinde görünür** | **Gizli Saldırı**: S-02 makbuzunda incelikli/menzilli silah + isabet + dezavantaj olmaması + avantaj veya hedefe 5 fit içindeki başka bir düşman; seviye başına 1d6/tek sayı seviyelerde yukarı yuvarlama, kritik isabette iki kat zar; Combat Owner'da tur başına tek atomik harcama ve tur başlangıcında yenileme | Gizli Saldırı'yı uygun saldırılar arasında oyuncunun seçebilmesi (mevcut sürüm ilk uygun isabette otomatik uygular); Kurnaz Eylem'in Atıl/Çekil/Gizlen hareket, görüş, Gizlilik ve fırsat saldırısı kuralları; fırsat saldırısı gibi tepki saldırılarında Gizli Saldırı |
| Sorcerer | Büyü Kaynağı puan havuzu; metamagic seçim sayısı kapısı | Metamagic ve Esnek Büyü arayüz akışları | Metamagic'in büyü receipt'ini sunucuda dönüştürmesi ve puanı atomik tüketmesi doğrulanmadı | Her metamagic seçeneği için maliyet, hedef/menzil/eylem zamanı ve büyü sonucu dönüşümü |
| Warlock | Ahit yuvaları, bilinen invocation sayısı ve Mistik Arkanum seviyeleri | Büyü ve invocation seçim akışları | Ahit/Invocation seçim kilidi; Kılıç Ahdi + Thirsting Blade ile **Ekstra Saldırı**; büyü saldırısı ölçeklemesinde Eldritch Blast örneği mevcut | Invocation etkilerinin tek tek handler'ları; Arkanum kullanım/yenileme; büyü kaynağının atış receipt'iyle atomik tüketimi |
| Wizard | Gizemli Yenilenme kaynağı ve geri kazanılabilir büyü seviyesi | Gizemli Yenilenme paneli ve büyü kitabı akışı | Bu özellik için S-02'de atomik kullanım receipt'i doğrulanmadı | Kısa dinlenme şartı, günlük kullanım kilidi ve seçilen yuvaların sunucuda atomik geri yüklenmesi |

### Ana dalda gerçekten sunucuya bağlanmış ortak mekanik

`20261228210000_s02_paladin_lay_on_hands_2014.sql`, Paladin'in Kutsal Dokunuş iyileştirme kolunu sunucu otoriteli hâle getirir. Havuz Paladin seviyesi × 5'tir; sunucu gerçek eksik HP kadar puan harcar. İstek sırasında ve Combat Owner commit'inde hedefin bağlı sahne tokenları arasındaki 2014 kare-ızgarası mesafesi yeniden hesaplanır; hedef 5 fitten uzaktaysa, konumu/ızgarası doğrulanamıyorsa veya işlem sırasında uzaklaşmışsa HP, havuz ve eylem değiştirilmez. Başarılı iyileştirme, HP ve Bilinçsiz durumunu, havuz puanını ve ana eylemi tek transaction'da günceller. Kısa dinlenme havuzu yenilemez; uzun dinlenme Paladin seviyesi × 5'e tamamlar. Bu sürüm yalnızca iyileştirme koludur: zehir/hastalık temizliği ve savaş dışı kullanım yoktur. Mesafe hesabı duvar/engel görüş çizgisini otomatik çözmez; GM sahne engellerini ayrıca gözetmelidir. Harita ızgarası ve karakter tokenı yoksa uzak hedef kullanımına güvenli biçimde izin verilmez.

`20261229010000_s02_rogue_sneak_attack_2014.sql`, Düzenbaz'ın Gizli Saldırısını mevcut silah saldırısı makbuzuna bağlar. Kanguen 2014 koşulları sunucu tarafında kontrol edilir: incelikli veya menzilli silah, isabet, etkili dezavantaj olmaması ve avantaj ya da hedefe 5 fit içindeki başka bir düşman. Yakın düşman, saldırganın kendisi olamaz; etkisizleştirilmiş/sersemlemiş/paralize vb. durumdaki yaratık sayılmaz. Ek zar sayısı Düzenbaz seviyesinin yarısının yukarı yuvarlanmasıdır; kritik isabette iki kat zar atılır ve toplam hasara aynı makbuzda eklenir. Combat Owner, hasar transaction'ı başarılı olduktan sonra tur başına kullanım bayrağını atomik tüketir; tur ilerletilince bayrak yenilenir. Mesafe/ayak izi doğrulanamazsa yakın düşman koşulu kabul edilmez. Bu sürüm uygun ilk isabette Gizli Saldırıyı otomatik kullanır; oyuncunun aynı turdaki sonraki uygun saldırı için saklama seçimi henüz UI/işlem sözleşmesine bağlanmadı. Kurnaz Eylem ve tepki/fırsat saldırısı yolu bu PR'ın kapsamı dışındadır.

`20261228190000_s02_second_wind_2014.sql`, Savaşçı'nın İkinci Rüzgârını S-02 ve V5 Combat Owner üzerinden canlıya bağlar. 1d10 + Savaşçı seviyesi iyileştirme zarını sunucu üretir; karakter sınıf/seviyesi, aktif tur, bonus eylem, kalan özellik kullanımı ve HP sonucu yeniden doğrulanır. Kaynak kullanımı, bonus eylem ve gerçek HP iyileştirmesi tek transaction'da uygulanır; tekrarlanan makbuz ikinci kez iyileştirme yapmaz. Kısa veya uzun dinlenme özelliğin tek kullanımını yeniler. Migration 29 Aralık 2026'da canlı projeye uygulanmıştır.

`20261228140000_s02_extra_attack_loading_v1.sql` içindeki `gm_s02.attack_action_attack_count_2014`, desteklenen **tek sınıflı** kayıtlar için Savaşçı (5/11/20), Barbar, Keşiş, Paladin, Kolcu (5), Yiğitlik Ozanı (6) ve Kılıç Ahdi + Thirsting Blade Sehharı (5) Ekstra Saldırı sayılarını hesaplar. Saldırı eylemi bütçesi receipt uygulanırken tüketilir; Doldurma silah kısıtı da sunucu tarafında denetlenir. Bu V1 yardımcısı çoklu sınıf seviyesini hesaplamaz ve bir sınıf özelliği handler'ı değildir.

Ana arayüzde `activeClassActions` bazı sınıf özelliklerini oyuncu komutu olarak gösterir. Komut/prompt varlığı, kaynağın S-02 tarafından tüketildiği veya Combat Owner tarafından uygulandığı anlamına gelmez.

Ortak Combatant Engine hasar, iyileştirme, geçici HP, durum ekleme/kaldırma, kurtulma sonucu ve süre/etki yaşam döngüsü gibi genel olayları uygular. Bu genel olay tiplerinin bulunması, her sınıfa özgü özelliğin çözümleyicisinin mevcut olduğu anlamına gelmez.

## Bir özelliğin tamamlanma kabul koşulları

Bir özellik ancak aşağıdaki koşulların tamamı karşılandığında **mekanik olarak entegre** sayılır:

1. **Kazanım ve önkoşul:** Sınıf seviyesi, alt sınıf, hüner/ASI seçimi ve özellik önkoşulları sunucudaki karakter kaydından doğrulanır.
2. **Kullanım izni:** İsteği yapan oyuncu, aktif karakter ve GM tarafından açık olan tur/karşılaşma bağlamı doğrulanır. Tarayıcıdan gelen kaynak miktarı veya hedef sonucu güvenilir kabul edilmez.
3. **Eylem ekonomisi:** Ana eylem, bonus eylem, tepki, saldırı bütçesi ve tetikleyici koşulları 2014 kuralına göre denetlenir.
4. **Kaynak tüketimi:** Kaynak yalnızca başarılı işlem receipt'iyle; revision/idempotency koruması altında atomik tüketilir. Reddedilen veya tekrarlanan istek ikinci kez harcama yapmaz.
5. **Etki:** Hasar/iyileştirme/geçici HP/durum/hareket/diğer etki Combat Owner üzerinden Combatant Engine'e uygulanır; çıktı savaş durumuna yansır.
6. **Yenileme:** Kısa/uzun dinlenme ve tur/karşılaşma yenilemeleri sınıfa ve özelliğe göre sınırlandırılır.
7. **Regresyon:** Başarılı kullanım, yetersiz kaynak, yanlış seviye, yanlış hedef, eylem bütçesi ihlali, eşzamanlı tekrar ve receipt tekrar oynatma test edilir.

## Önerilen entegrasyon sırası

1. **Düzenbaz — Kurnaz Eylem ve Gizli Saldırı:** Bonus eylem kullanımı; avantaj/komşu müttefik ve dezavantaj koşulları; tur başına tek Gizli Saldırı; kritik vuruşta ek zarların ikiye katlanması; saldırı makbuzuyla atomik uygulama.
2. **Barbar — Öfke:** Kullanım hakkı, bonus eylem, tur/hasar tetikleyicileri, fiziksel hasar direnci ve ek yakın dövüş hasarı.
3. **Keşiş — İçsel Enerji:** Darbe Yağmuru, Savunmaya Geç ve Rüzgâr Adımı için bonus eylem/tepki, kaynak ve durum etkileri.
4. **Ozan ve Rahip:** Ozan Esini hedef/zar makbuzu; İlahi Kanal seçenekleri ve ortak kullanım havuzu.
5. **Druid, Savaşçı ve Paladin alt özellikleri:** Vahşi Biçim; Eylem Patlaması/Yılmaz/manevralar; İlahi Vuruş ve Kutsal Dokunuş'un zehir/hastalık temizleme kolu.
6. **Karakter oluşturma ve ilerleme açıkları:** Irk/geçmiş, yetenek puanı satın alma, başlangıç ekipmanı, hüner/ASI doğrulaması ve çoklu sınıf kayıt/HP eşitliği.
7. **Büyü sınıfı özellikleri:** Metamagic, invocation etkileri, Mistik Arkanum, Gizemli Yenilenme ve Doğal Yenilenme.

**Kapsam sınırı:** Bu matris denetim ve kabul planıdır; yeni canlı RPC/migration, canlı oda verisi veya oyuncu karakteri değişikliği içermez. #86 motorunun ana dala alınmış veya canlı save/combat akışına bağlanmış olduğu anlamına gelmez.


**29 Aralık 2026 — Sınıf eylemleri arayüzü:** Düzenbaz için Kurnaz Eylem artık sınıf özellikleri alanında tek kart olarak görünür ve Atıl/Çekil/Gizlen seçeneklerini ayrı bonus eylem düğmeleri olarak sunar. Barbar için Öfke düğmesi aynı alanda görünür; seviye formülünden gelen azami kullanım sayısı, mevcut kayıtlı sayaç varsa kalan kullanım ve öfke hasar bonusu gösterilir. Bu arayüz değişikliği, düğmenin GM hamle taslağı oluşturmasından ibarettir; Kurnaz Eylem'in sahne konumu/hareket/örtü ve Gizlilik sonucu ile Barbar Öfkesi'nin sunucu kaynak tüketimi, saldırı hasarına eklenmesi ve fiziksel hasar direnci henüz S-02/V5 tarafından atomik uygulanmıyor. Bu nedenle tablo durumları yalnızca UI görünürlüğünü kanıtlar; mekanik entegrasyon kabulü değildir.


**29 Aralık 2026 — Barbar Öfkesi V5 sahibi:** PR #114, S-02 receipt → imzalı Runtime → Combat Owner yoluyla Öfke başlangıç/erken bitişini, kaynak ve bonus eylem tüketimini, durum/karakter projeksiyonunu ve uzun dinlenme yenilemesini tek transaction’da uygular. Hasar resolver fiziksel üç hasar türü direncini; saldırı receipt’i Kuvvet tabanlı yakın dövüş hasar bonusunu; S-02 kontrol/kurtarma zarları Kuvvet avantajını uygular. Öfke başlarken konsantrasyon kapanır. 15. seviye yalnızca eylemsizlik bitişini kaldırır; 10 tur ve bayılma bitişleri sürer. Kabul testi gerçek saldırı makbuzu, HP direnci, ağır zırh, avantaj, idempotency ve dinlenme yenilemeyi kapsar. Canlı dağıtım bu PR merge edildikten sonraki deploy adımına bırakılmıştır.
