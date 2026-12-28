# D&D 5e 2014 — Ekipman Kuralları Denetimi (V1)

**Tarih:** 2026-12-28  
**Durum:** Kaynak taraması ve mevcut kod denetimi tamamlandı; henüz oyun kodu veya veritabanı değiştirilmedi.  
**Kapsam:** 5eTürkçe Quick Reference > Ekipman altındaki dokuz bölüm.

## 1. Kanonik kaynaklar ve denetim izi

### Kanguen / 5eTürkçe

- Quick Reference: https://kanguen.github.io/quickreference.html#quickreference,0
- Kaynak JSON: https://github.com/kanguen/kanguen.github.io/blob/master/data/quickreference.json
  - Denetimde okunan Git blob SHA: `584120bf97003eccf2f4bf5a515a34873b3b87f0`
- Temel eşya kataloğu: https://github.com/kanguen/kanguen.github.io/blob/master/data/basicitems.json
  - SHA: `89792673abd8e1eee95d1790e88023820765940e`
- Büyülü eşya kataloğu: https://github.com/kanguen/kanguen.github.io/blob/master/data/items.json
  - SHA: `4abe4b42b3b76fe3d8343a99895037790771380d`
- Büyülü eşya varyantları: https://github.com/kanguen/kanguen.github.io/blob/master/data/magicvariants.json
  - SHA: `b027cd77b1da59da3afa6593ad5bdbd53a5e1a48`

### GM Masası

- Denetlenen dal: `main`
- Üretim arayüz dosyası: https://github.com/RazielSekai/gm-masasi-cloud/blob/main/s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html
  - Git blob SHA: `f9fdae40d6007e37111fa36fcd0c9e8596b235e3`
- S-02 RPC envanteri: https://github.com/RazielSekai/gm-masasi-cloud/blob/main/s02/rpc-inventory.md
- V5 canlı oynanabilirlik kapısı: https://github.com/RazielSekai/gm-masasi-cloud/blob/main/docs/V5_PRODUCTION_PLAYABILITY_GATE_2026-12-26.md

Bu belge yalnızca denetim kaydıdır. Canlı Supabase, Edge Function, oyun odası veya karakter verisine dokunulmamıştır.

## 2. Kaynak kapsamı

Ekipman menüsünün dokuz alt bölümü:

1. Macera Tertibatı
2. Zırh ve Kalkanlar
3. Masraflar
4. Binekler ve Araçlar
5. Başlangıç Ekipmanı
6. Aletler
7. Ticari Mallar
8. Servet
9. Silahlar

Quick Reference kaynak verisinde bu dokuz bölüm altında 159 metin bloğu, 15 tablo ve 119 adlandırılmış alt başlık / eşya açıklaması tespit edildi. Bu sayılar kaynak JSON'un yapısal sayımıdır; bağımsız kural sayısı olarak yorumlanmamalıdır.

İlgili tabloların kapsamı:

- Macera Tertibatı: 108 satırlı eşya/fiyat/ağırlık tablosu ve 13 satırlı kap kapasitesi tablosu.
- Zırh ve Kalkanlar: 17 satırlı zırh/kalkan tablosu ve 4 satırlı giyme/çıkarma tablosu.
- Masraflar: yaşam tarzı, yiyecek-içecek-konaklama ve hizmet tabloları.
- Binekler ve Araçlar: hayvan hızı/taşıma kapasitesi, koşum/çekilen araç ve su aracı tabloları.
- Başlangıç Ekipmanı: sınıfa göre başlangıç parası tablosu.
- Aletler: 39 satırlı alet/fiyat/ağırlık tablosu.
- Ticari Mallar: 13 satırlı mal/değer tablosu.
- Servet: para birimleri arası standart takas oranları.
- Silahlar: 41 satırlı silah tablosu.

## 3. Mevcut GM Masası uygulamasında doğrulananlar

### 3.1 Envanter veri modeli — mevcut

`inventoryState` içinde şu alanlar bulunuyor:

- Para birimleri: cp, sp, ep, gp, pp.
- Eşya örnekleri: kararlı `instanceId`, katalog kimliği, ad, miktar, kuşanma yuvası, not.
- Eşya durumu: tanımlanmış mı, uyum sağlanmış mı, etkin mi, iki elle mi tutuluyor.
- Kaynaklar: yük, kullanım sayacı, yenilenme türü ve eylem kaynakları.
- Eşya etkileri, takılmış varyantlar, tetikleyici olay kayıtları ve etkin süreli etkiler.

Kağıt bebek / anatomik kuşanma arayüzü mevcut. Karakterin kuşanılmış eşyası ve çantası farklı gösteriliyor.

### 3.2 Katalog kapsamı — kısmi

Arayüz çevrimiçi olarak üç Kanguen kaynağını yüklüyor:

- `basicitems.json`: 59 temel kayıt (silah, zırh, kalkan ve cephane türleri).
- `items.json`: 386 büyülü eşya.
- `magicvariants.json`: 53 büyülü eşya varyantı.

Çevrimiçi temel katalog verisi 37 silah, 8 cephane, 13 zırh ve 1 kalkan tür kaydı içeriyor. Bu kapsama, Quick Reference'taki genel macera tertibatının tamamı dahil değil.

Quick Reference'ta bulunan sıradan macera eşyaları, kaplar, aletler, ticari mallar, hizmetler, binekler ve araçlar için mevcut katalog yükleyicisinde karşılık gelen ayrı bir veri kaynağı yok. Kullanıcı özel eşya ekleyebiliyor; ancak özel eşya varsayılan olarak kurallı fiyat, ağırlık, kapasite veya otomatik etki kazanmış olmuyor.

Çevrimiçi katalog yüklenemezse kullanılan yerleşik fallback 32 kayıt içeriyor ve tam 5e ekipman kataloğunun yerine geçmiyor.

**Sonuç:** Silah/zırh ve büyülü eşya kataloğu var; gündelik macera ekipmanı kataloğu kapsam bakımından eksik.

### 3.3 Zırh Sınıfı — temel hesap mevcut

`calculateArmorClass` fonksiyonu:

- Hafif zırh: katalog AC değeri + tam Çeviklik değiştiricisi.
- Orta zırh: katalog AC değeri + en fazla +2 Çeviklik değiştiricisi.
- Ağır zırh: sabit AC; Çeviklik değiştiricisi eklenmiyor.
- Kalkan: katalogdaki AC bonusu (standart kalkan için +2).
- Zırh yokken: temel zırhsız savunma, Barbar/Keşiş zırhsız savunması, Ejder Soyu veya ırksal doğal zırh adayları arasından uygun en yüksek temel formül.
- Temel formüle kalkan ve etkin eşya AC bonusları ekleniyor.

Dolayısıyla önceki eski notlardaki “AC yalnızca zırhsız temel hesap” tespiti artık güncel `main` dosyası için geçerli değil. Zırh/kalkan AC hesabı var.

### 3.4 Zırh gücü gereksinimi ve hareket — kısmi

Ağır zırhın Kuvvet gereksinimi katalog tanımında tutuluyor. Kuvvet gereksinimi karşılanmadığında yürüme hızından 10 fit düşülmesi `calculateMovement` içinde uygulanıyor.

Ancak büyülü Mithral varyantına eklenen `ignoreStrengthRequirement` işaretinin hareket hesabında tüketildiği görülmedi. Varyantın gereksinim muafiyeti bu nedenle güvenilir biçimde tamamlanmış kabul edilmemeli.

### 3.5 Zırh/kalkan yeterliliği — GM'ye uyarı, tam mekanik değil

`inventoryArmorProficient` ve `inventoryShieldProficient` fonksiyonları bulunuyor. Ancak mevcut dosyada bu kontrollerin doğrulanabilen kullanım noktası, GM'ye giden ekipman özetine uyarı yazılması.

Özet, yeterlilik yoksa şu etkileri GM'ye bildiriyor:

- Kuvvet/Çeviklik temelli yetenek kontrollerinde dezavantaj.
- Kuvvet/Çeviklik kurtulma zarlarında dezavantaj.
- Kuvvet/Çeviklik saldırı zarlarında dezavantaj.
- Büyü yapamama.

Bu uyarı, kontrollerin bütün zar ve büyü giriş noktalarında merkezi olarak zorlandığını kanıtlamıyor. Eşya kuşanma işlemi de yeterlilik yok diye işlemi reddetmiyor.

**Durum: Kısmi / merkezi kural denetimi gerekiyor.**

### 3.6 Zırhın gizlenmeye etkisi — doğrulanmış otomatik uygulama bulunamadı

Zırh katalog verisindeki gizlenme dezavantajı ayrı bir kural olarak merkezi beceri kontrolüne bağlanmış görünmüyor. Mithral varyantı `noStealthDisadvantage` işaretini üretiyor; fakat denetlenen dosyada bu işaretin Gizlenme zarına uygulandığı bir tüketim noktası bulunamadı.

**Durum: Eksik veya en azından bu istemci dosyasında kanıtlanmamış.**

### 3.7 Ağırlık ve taşıma kapasitesi — hesap fonksiyonları tanımlı, kullanım zinciri yok

İki fonksiyon mevcut:

- `inventoryWeight(state)`: katalog ağırlığı × miktar toplamı.
- `inventoryCarryLimit(character)`: Kuvvet × 15 lb.

Ancak denetlenen dosyada bu fonksiyonların tanımlarından başka çağrıları bulunamadı. Bu nedenle ağırlık toplamı veya standart taşıma kapasitesi oyun akışında uygulanıyor kabul edilemez.

Ayrıca şu kurallar tek bir mekanik akışta doğrulanmadı:

- Taşıma kapasitesi aşımının kontrol edilmesi.
- İtme/çekme/kaldırma sınırı (standart taşıma kapasitesinin iki katı).
- Boyut kategorisine göre taşıma kapasitesi çarpanı.
- Kap/çantaların hacim ve yük sınırları.
- Bineklerin taşıma kapasitesinin yolcu ve yük ile ilişkilendirilmesi.
- İsteğe bağlı Yük/Encumbrance kuralının ayrı kampanya ayarı olması.

**Durum: Eksik bağlantı.** Yalnızca iki yardımcı fonksiyonun bulunması, kuralın uygulandığı anlamına gelmiyor.

### 3.8 Silah hesaplaması — bazı temel kurallar mevcut, özellik kapsamı doğrulanmalı

`inventoryWeaponAttack` şu hesapları yapıyor:

- Yakın dövüş silahı için Kuvvet; menzilli silah için Çeviklik.
- Beceri (Finesse) özelliğinde Kuvvet veya Çeviklikten yüksek olanı seçme.
- Silah yeterliliği varsa seviye tablosundan uzmanlık bonusu ekleme.
- Çok yönlü silahın iki elle kullanılıyorsa ikinci hasar zarını kullanması.
- Okçuluk ve Düello dövüş tarzı gibi bazı ilgili bonuslar.
- İkinci el saldırısında iki silahla dövüşme koşuluna göre eylem türü ve hasar değişikliği.
- Ek hasar ve bazı kritik eşya etkileri.

Kuşanma işlemi iki elle kullanılan silah + kalkan ve iki silah kurallarının bazı kombinasyonlarını engelliyor. İkinci silah için iki silahın da Hafif olması veya Çift Silah Kullanıcısı hüneri şartı kontrol ediliyor.

Bununla birlikte saldırı çözümünde aşağıdaki silah özelliklerinin tamamının zorlandığı gösterilemedi:

- Ağır silahı Küçük boyutlu yaratığın dezavantajla kullanması.
- Menzilin normal/uzun aralık ayrımı ve uzun menzil dezavantajı.
- Düşman 5 fit yakınındayken menzilli saldırı dezavantajı.
- Kurmalı özelliğinin saldırı sayısını sınırlaması.
- Cephane bulunmaması halinde saldırının engellenmesi.
- Cephanenin doğru silah ailesiyle eşleşmesi ve tüketiminin garantilenmesi.
- Fırlatılan silahın saldırı türü, menzili ve uygun yetenek değiştiricisi.
- Erişim, özel silah ve doğaçlama silah kuralları.

Mevcut cephane eşleştirme fonksiyonu cephane arıyor; ancak saldırı akışında eşleşen cephane bulunmadığında işlemin her durumda durdurulduğu doğrulanmadı. Bu, açık kabul testi gerektiriyor.

Silah saldırısı işlevinde eski `dnd_roll_dice` çağrıları da bulunuyor. S-02 geçiş dokümanı mekanik amaçlı eski `dnd_roll_dice` yolunun kapalı olduğunu söylüyor. Bu saldırı butonunun güncel S-02/V5 makbuz akışıyla uçtan uca bağlandığı ayrıca kanıtlanmalı; yalnızca hesaplama fonksiyonunun bulunması canlı saldırının çalıştığını kanıtlamaz.

### 3.9 Eşya eylemleri, yükler ve uyum — kısmi/karma otomasyon

Doğrulanan özellikler:

- Eşya eylemlerinin eylem/bonus eylem/tepki türü olarak kaydedilmesi.
- Eylem kullanım hakları ve yük maliyeti doğrulaması.
- Kaynak tüketilmeden önce yeterli kullanım/yük kontrolü.
- Kısa dinlenme, uzun dinlenme veya şafak yenilenmesi için sayaçlar.
- Uyum gerektiren eşyaların takibi; en fazla üç eşya uyumu.
- Bazı iksirlerin doğrudan iyileştirme uygulaması.
- Bazı etkin etkilerin kampanya saati/olay tetikleyicileriyle takip edilmesi.
- Büyü tomarının başarılı kullanım onayına kadar envanterde tutulması.

Büyülü eşya otomasyon değerlendirmesi `automatic`, `partial`, `gm` ve `invalid` seviyelerini ayırıyor. Bu doğru bir yön: kaynak açıklaması otomatik çözüm varmış gibi kabul edilmiyor.

Açık işler: Her bir büyülü eşya için otomasyon raporu ve test kanıtı; hedefe uygulanan etkilerin ortak savaş durumuna güvenli şekilde aktarılması; koşullu eylem ve tepki masraflarının V5 eylem sahibine bağlanması.

### 3.10 Para ve ekonomi — V4 işlem sözleşmesi var; UI yolu ayrıca kapatılmalı

V4 doğrulayıcısı:

- `currency_ops` işlemlerini kabul ediyor.
- `credit`, `debit`, `transfer` eylemlerini ayırıyor.
- cp/sp/ep/gp/pp alanlarını tam sayı ve negatif olmayan değer olarak doğruluyor.
- Kaynak bakiyenin yetersiz olmasını engelliyor.
- Her işlem için benzersiz `op_id` istiyor.
- Alışveriş ve satış için `bundle_id` zorunlu tutuyor.
- Alışverişte aynı pakette eşya ekleme, satışta aynı pakette eşya çıkarma şartı koyuyor.

Bu, ekonomi motoru için iyi bir sunucu sözleşmesi temeli.

Ancak karakter formu envanter para alanını değiştiren bir `data-inventory-currency` giriş işleyicisi de içeriyor. Bu istemci düzenleme yolunun kaydetme yetkisi ve V4 para işlem sözleşmesiyle ilişkisi ayrıca test edilmeli; ekonomi bakiyesi oyuncu tarafından doğrudan değiştirilebilir olmamalı.

Para dönüşüm tablosu, hazine satışı, ekipman ve büyülü eşya satış kuralları, yaşam tarzı masrafları, konaklama ve hizmet satın alımı tek bir sunucu taraflı ödeme/işlem akışına bağlanmalı. Fiyat kararı, kaynağın izin verdiği yerde GM kararı olarak kalmalı; uygulama otomatik fiyat uydurmamalı.

## 4. Uygulanabilir kural gereksinimleri

Aşağıdaki kimlikler ekipman kural sözleşmesi için önerilen kalıcı kimliklerdir.

| Rule ID | Gereksinim | Öncelik | Mevcut durum |
|---|---|---:|---|
| EQ-ARM-001 | Hafif/orta/ağır zırh AC formülleri | P0 | Temel hesap mevcut |
| EQ-ARM-002 | Kalkan AC bonusu ve el yuvası uyumu | P0 | Temel hesap/kuşanma mevcut |
| EQ-ARM-003 | Zırh/kalkan yeterliliği cezalarını tüm ilgili kontrollerde uygula | P0 | GM uyarısı var, merkezi enforcement kanıtlanmadı |
| EQ-ARM-004 | Zırh gizlenme dezavantajı ve Mithral istisnası | P0 | Otomatik uygulama kanıtlanmadı |
| EQ-ARM-005 | Ağır zırh Kuvvet gereksinimi ve -10 fit hız | P0 | Temel hareket cezası mevcut; varyant istisnası kontrol edilmeli |
| EQ-ARM-006 | Zırh/kalkan giyme ve çıkarma süreleri | P1 | Envanterde oyun zamanı aksiyonu doğrulanmadı |
| EQ-INV-001 | Tüm sıradan ekipman kataloğu (fiyat, ağırlık, kural metni) | P0 | Temel macera eşyaları eksik |
| EQ-INV-002 | Ağırlık toplamı ve standart taşıma kapasitesi | P0 | Fonksiyonlar var; çağrı zinciri yok |
| EQ-INV-003 | Kap hacmi ve yük kapasitesi | P1 | Veri/uygulama bağlantısı yok |
| EQ-WPN-001 | Silah yeterliliği, Finesse ve temel saldırı/hasar | P0 | Temel hesap mevcut |
| EQ-WPN-002 | Ağır, Hafif, Kurmalı, Menzil, Erişim, Özel, Fırlatma, Çift El, Değişken | P0 | Kısmi; her özelliğe kabul testi gerekli |
| EQ-WPN-003 | Cephane zorunluluğu, eşleşmesi ve tüketimi | P0 | Eşleşme/tüketim var; eksik cephanede durdurma kanıtlanmadı |
| EQ-ECO-001 | Para birimi dönüşümü ve negatif bakiye koruması | P0 | V4 doğrulaması mevcut |
| EQ-ECO-002 | Alışveriş/satış eşya+para işlemini aynı bundle içinde atomik uygula | P0 | V4 sözleşmesi mevcut; sunucu kabul testi gerekli |
| EQ-ECO-003 | İstemci doğrudan bakiye değişikliğini kapat | P0 | Düzenleme alanı mevcut; inceleme gerekli |
| EQ-GEAR-001 | Aletler ve alet yeterliliği kontrolleri | P1 | Katalog ve oyun akışı eksik |
| EQ-MOUNT-001 | Binek hızı/taşıma kapasitesi ve araç yükü | P1 | Katalog/oyun akışı eksik |
| EQ-COST-001 | Yaşam tarzı, konaklama, yiyecek, hizmet giderleri | P1 | Katalog/işlem akışı eksik |
| EQ-ATT-001 | Uyum gereksinimi, sınırlama ve üç eşya sınırı | P1 | Temel uygulama mevcut |

P0, karakter ve savaş hesabını hatalı veya suistimale açık bırakacak kuralların önce tamamlanması anlamına gelir. P1, ekipman ve macera döngüsünü tamamlayan ikinci dilimdir.

## 5. İlk kabul testi paketi

Aşağıdaki testler Kanguen kurallarının GM Masası'ndaki davranışını doğrulamak için kullanılmalı. Bunlar henüz çalıştırılmış testler değil; kabul kriterleridir.

### Zırh / kalkan

1. Çeviklik 18 (+4) ve deri zırh: AC 15.
2. Çeviklik 18 (+4) ve örme gömlek: AC 15 (orta zırh sınırı +2).
3. Çeviklik 8 (-1) ve plaka zırh: AC 18; negatif Çeviklik cezası uygulanmaz.
4. Plaka zırh + Kuvvet 14: zırhın AC'si 18 kalır, yürüme hızı 10 fit azalır.
5. Aynı karakterin Kuvveti 15 olduğunda hız cezası kalkar.
6. Kalkan takıldığında AC +2 olur; iki elli silah ile birlikte kuşanma reddedilir.
7. Zırh yeterliliği olmayan karakterin Kuvvet/Çeviklik kontrolleri, ilgili kurtulma zarları ve ilgili saldırıları dezavantajlı olur; büyü yapması reddedilir.
8. Pullu zırh, yarı plaka ve ağır zırh ile Gizlenme dezavantajı uygulanır; Mithral istisnası bunu kaldırır.
9. Hafif/orta/ağır zırh ve kalkanın giyme/çıkarma süresi kampanya zamanına doğru eklenir.

### Ağırlık / ekipman

10. Eşya ağırlığı miktarla çarpılır ve toplam yük hesaplanır.
11. Kuvvet 10 karakterin standart taşıma sınırı 150 lb olur; sınırı aştığında hareket/taşıma kuralları uygulanır.
12. Boyut kategorisi ve itme/çekme/kaldırma hesapları doğru çarpanlarla işler.
13. Sırt çantası, kese, sandık ve diğer kapların hem hacim hem ağırlık sınırları uygulanır.
14. Taşıma kapasitesinin opsiyonel yük kuralı kampanya ayarına bağlıdır; standart kuralın yerine sessizce geçmez.

### Silah / cephane

15. Finesse hançerinde Kuvvet +1, Çeviklik +3 ise saldırı Çeviklik ile hesaplanır.
16. Silah yeterliliği yoksa uzmanlık bonusu eklenmez.
17. Ağır silah kullanan Küçük boyutlu karakter dezavantaj alır.
18. Uzun menzilde saldırı dezavantaj alır; normal menzilin ötesi hedeflenemez.
19. Düşman 5 fit yakınındayken menzilli silah saldırısı dezavantaj alır (ilgili özellik istisnası yoksa).
20. Kurmalı silahın tek saldırı sınırı eylem/ek eylem/tepki başına korunur.
21. Gerekli cephane yoksa saldırı engellenir; uygun mühimmat kullanılır ve tam bir adet tüketilir.
22. Fırlatma özelliğinde saldırı menzili ve doğru yetenek değiştiricisi kullanılır.
23. İki silahla dövüşte bonus eylem tüketilir; hasara yetenek değiştiricisi yalnız kuralın izin verdiği şekilde eklenir.

### Ekonomi / kaynaklar

24. Satın alma aynı `bundle_id` ile eşya ekler ve para düşer; ikisinden biri başarısızsa ikisi de uygulanmaz.
25. Satış aynı `bundle_id` ile eşya çıkarır ve para ekler; ikisinden biri başarısızsa ikisi de uygulanmaz.
26. Para transferi kaynak bakiyeyi eksiye düşüremez.
27. Aynı `op_id` tekrarlandığında aynı işlem ikinci kez uygulanmaz.
28. Oyuncu arayüzünden para alanını düzenlemek bakiye değiştiremez; para yalnız yetkili ekonomi işlemiyle değişir.

## 6. Uygulama sırası

1. **Ekipman veri kataloğu:** Kanguen'in macera tertibatı, zırh, silah, alet, ticari mal, hayvan ve araç kaynaklarını tek şema altında normalize et. Kaynak adı, fiyat, ağırlık, kapasite, kural açıklaması ve sürüm/hash sakla.
2. **Ekipman Rule Engine:** AC, yeterlilik, zırh gizlenmesi, Kuvvet gereksinimi, silah özellikleri, cephane, yük ve kapasiteleri saf/deterministik fonksiyonlara taşı.
3. **Ortak kural bağlayıcısı:** Saldırı, yetenek kontrolü, kurtulma zarı, büyü, hareket, karakter kağıdı ve GM context aynı kural sonucunu kullansın. GM'ye metin uyarısı bırakmak tek başına yeterli sayılmasın.
4. **Ekonomi sahibi:** Bakiye güncellemelerini yalnız sunucu otoriteli `currency_ops` üzerinden uygula; eşya ve para hareketini atomik bundle yap.
5. **Testler:** Yukarıdaki testler birim + entegrasyon + tekrar/çakışma testleri olarak uygulanır. Kampanya/oda/karaktere özel yamalar kabul edilmez.

## 7. Açık güvenlik ve canlı geçiş notu

V5 canlı oynanabilirlik kapısı, saldırı makbuzu → Combat Owner → hedef HP uygulaması ve ilgili tur/migration zincirinin üretimde tam dağıtılmadığını belirtir. Ekipman/weapon UI'sında görünen istemci hesaplaması, canlıda güvenli HP yazma yolunun hazır olduğu anlamına gelmez.

Bu nedenle ekipman kural motoru önce kod ve izole testlerde tamamlanmalı. Canlı migration, Edge deployment, mevcut karakter/oda verisine dönük backfill veya para/enventar düzeltmesi bu denetim kapsamında yapılmamalıdır.

---
**V1 karar:** GM Masası'nın zırh AC hesaplaması ve envanter/kuşanma altyapısı sıfırdan yazılmayacak. Mevcut doğru parçalar korunacak; asıl iş bunları eksik 2014 kuralları, tam ekipman verisi ve merkezi enforcement ile tamamlamak.