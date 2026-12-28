# D&D 5e 2014 — Sınıf Mekanikleri Kabul Matrisi

**Denetim tarihi:** 28 Aralık 2026  
**Ana dal denetim tabanı:** `ce76e5ee9731b3a6656ceb33c3029f2baa5153a6`  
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
| Barbar | Öfke kullanımı/hasar bonusu ve Zırhsız Savunma formülü | Öfke, Gözü Kara Saldırı | Bu iki özellik için sınıfa özel S-02 tüketim/etki handler'ı doğrulanmadı | Öfke durumunun süresi, direnç/hasar bonusu, saldırı kısıtları ve kullanım tüketimi |
| Ozan | Ozan Esini kullanım sayısı ve zar türü | Ozan Esini | Ozan Esini hedef receipt'i ve sunucu kaynak tüketimi doğrulanmadı | Hedef, menzil, zar ekleme, kullanım ve dinlenme yenilemesi |
| Rahip | Rahip/Paladin ortak İlahi Kanal kullanım sayısı; kullanımlar yığılmaz | İlahi Kanal | Alan özelliğine göre sunucu handler'ı doğrulanmadı | Alan seçimi, her Kanal seçeneğinin hedef/zar/etki kuralları ve ortak havuz tüketimi |
| Druid | Vahşi Biçim sayısı, CR sınırı ve uçuş seviyesi | Vahşi Biçim; Doğal Yenilenme (Doğa Bilgesi) | Yaratık biçimine geçişi ve stat bloğu dönüşümünü yapan sunucu akışı doğrulanmadı | Uygun yaratık kataloğu, biçim HP'si/istatistikleri, süre, konsantrasyon ve dönüş/yenileme |
| Savaşçı | İkinci Rüzgâr, Eylem Patlaması, Yılmaz ve Savaş Ustası zar havuzu | İkinci Rüzgâr, Eylem Patlaması | **Ekstra Saldırı** ve Doldurma kısıtları S-02'de; diğer bu özelliklerin tüketim/etkileri doğrulanmadı | İkinci Rüzgâr iyileştirmesi; Eylem Patlaması ek eylem bütçesi; Yılmaz kurtulma yeniden atışı; manevralar |
| Keşiş | İçsel Enerji havuzu, Dövüş Sanatları zarı, Zırhsız Savunma ve hareket artışı | Darbe Yağmuru, Savunmaya Geç, Rüzgâr Adımı | Bu özelliklerin İçsel Enerji tüketimi ve etkileri S-02'de doğrulanmadı | Tur/bonus eylem kapıları, kaynak tüketimi, silahsız saldırılar ve durum/konum etkileri |
| Paladin | Kutsal Dokunuş havuzu ve İlahi Sezgi kullanımı | Kutsal Dokunuş, İlahi Sezgi, İlahi Vuruş | **Kutsal Dokunuş (iyileştirme)**: S-02 makbuzu, 5 fit sahne-ızgarası menzil doğrulaması, Combat Owner menzil tekrar kontrolü, HP + havuz + ana eylem atomik uygulaması ve uzun dinlenme yenilemesi; **Ekstra Saldırı** da S-02'de | Zehir/hastalık temizleme kolu, savaş dışı kullanım, harita engelleri/duvarlar üzerinden dokunma erişimi ve İlahi Vuruş'un isabet sonrası yuva tüketimi/hasarı |
| Kolcu | Büyü erişimi/yuva projeksiyonu | `activeClassActions` içinde sınıfa özel bir Kolcu eylemi yok | **Ekstra Saldırı** S-02'de; Kolcu alt sınıf/özellik etkileri doğrulanmadı | Avcı/Canavar Avcısı ve diğer alt sınıf özellikleri; işaret/iz sürme ve seviye kaynakları |
| Düzenbaz | Gizli Saldırı zarı ve uygunluk koşulları | Gizli Saldırı, Kurnaz Eylem | S-02'de isabet receipt'i vardır; Gizli Saldırı'nın sunucu tarafında tur başına bir kez ve uygunlukla ek hasar üretmesi doğrulanmadı | Avantaj/komşu müttefik/dezavantaj kontrolü, tur kimliği başına tek kullanım ve hasar receipt'ine ek zar |
| Sorcerer | Büyü Kaynağı puan havuzu; metamagic seçim sayısı kapısı | Metamagic ve Esnek Büyü arayüz akışları | Metamagic'in büyü receipt'ini sunucuda dönüştürmesi ve puanı atomik tüketmesi doğrulanmadı | Her metamagic seçeneği için maliyet, hedef/menzil/eylem zamanı ve büyü sonucu dönüşümü |
| Warlock | Ahit yuvaları, bilinen invocation sayısı ve Mistik Arkanum seviyeleri | Büyü ve invocation seçim akışları | Ahit/Invocation seçim kilidi; Kılıç Ahdi + Thirsting Blade ile **Ekstra Saldırı**; büyü saldırısı ölçeklemesinde Eldritch Blast örneği mevcut | Invocation etkilerinin tek tek handler'ları; Arkanum kullanım/yenileme; büyü kaynağının atış receipt'iyle atomik tüketimi |
| Wizard | Gizemli Yenilenme kaynağı ve geri kazanılabilir büyü seviyesi | Gizemli Yenilenme paneli ve büyü kitabı akışı | Bu özellik için S-02'de atomik kullanım receipt'i doğrulanmadı | Kısa dinlenme şartı, günlük kullanım kilidi ve seçilen yuvaların sunucuda atomik geri yüklenmesi |

### Ana dalda gerçekten sunucuya bağlanmış ortak mekanik

`20261228210000_s02_paladin_lay_on_hands_2014.sql`, Paladin'in Kutsal Dokunuş iyileştirme kolunu sunucu otoriteli hâle getirir. Havuz Paladin seviyesi × 5'tir; sunucu gerçek eksik HP kadar puan harcar. İstek sırasında ve Combat Owner commit'inde hedefin bağlı sahne tokenları arasındaki 2014 kare-ızgarası mesafesi yeniden hesaplanır; hedef 5 fitten uzaktaysa, konumu/ızgarası doğrulanamıyorsa veya işlem sırasında uzaklaşmışsa HP, havuz ve eylem değiştirilmez. Başarılı iyileştirme, HP ve Bilinçsiz durumunu, havuz puanını ve ana eylemi tek transaction'da günceller. Kısa dinlenme havuzu yenilemez; uzun dinlenme Paladin seviyesi × 5'e tamamlar. Bu sürüm yalnızca iyileştirme koludur: zehir/hastalık temizliği ve savaş dışı kullanım yoktur. Mesafe hesabı duvar/engel görüş çizgisini otomatik çözmez; GM sahne engellerini ayrıca gözetmelidir. Harita ızgarası ve karakter tokenı yoksa uzak hedef kullanımına güvenli biçimde izin verilmez.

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

1. **Ortak sınıf-özelliği işlem sözleşmesi:** Özellik kimliği, seviye/alt sınıf koşulu, eylem maliyeti, kaynak, hedef, zar/etki ve receipt alanlarını tanımlayan sunucu tarafı handler kaydı. #86 projeksiyon motoru yalnızca giriş verisi sağlar; S-02/Combat Owner tek otorite kalır.
2. **İlk uçtan uca dikey dilim — Savaşçı / İkinci Rüzgâr:** Bonus eylem uygunluğu, kısa/uzun dinlenmede yenilenen tek kullanım, 1d10 + Savaşçı seviyesi iyileştirme ve Combatant Engine healing olayı aynı receipt içinde uygulanır. Bu, sonraki sınıf özellikleri için örnek işlem olacak.
3. **Kaynak kullanan hareket/eylem özellikleri:** Keşiş İçsel Enerji, Barbar Öfkesi, Ozan Esini, Paladin şifa/İlahi Vuruş ve Druid Vahşi Biçim.
4. **Tetikleyici ve isabet-sonrası özellikler:** Düzenbaz Gizli Saldırı, Yılmaz, manevralar ve alt sınıf tepkileri.
5. **Büyü değiştiricileri ve karmaşık dönüşümler:** Metamagic, invocation etkileri, Arkanum ve Doğal Yenilenme.

**Kapsam sınırı:** Bu matris denetim ve kabul planıdır; yeni canlı RPC/migration, canlı oda verisi veya oyuncu karakteri değişikliği içermez. #86 motorunun ana dala alınmış veya canlı save/combat akışına bağlanmış olduğu anlamına gelmez.
