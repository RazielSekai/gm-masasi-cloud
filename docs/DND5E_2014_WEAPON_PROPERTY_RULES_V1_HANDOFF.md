# D&D 5e 2014 — Silah Özellikleri ve Mühimmat (V1)

**Tarih:** 2026-12-28  
**Dal:** `feature/equipment-weapon-property-rules-v1`  
**Kapsam:** Cephane özelliği, mühimmat aileleri, Ağır silah/Küçük kullanıcı dezavantajı ve mühimmatın atomik tüketimi.

## Kanonik kural kaynağı

D&D 5e 2014 PHB / Kanguen 5eTürkçe Quick Reference ve temel eşya kataloğu:

- Quick Reference: https://kanguen.github.io/quickreference.html#quickreference,0
- Temel eşya JSON: https://github.com/kanguen/kanguen.github.io/blob/master/data/basicitems.json

Yalnızca 2014 kuralları uygulanır. Menzilli silah sınıfı ile Cephane özelliği birbirinden ayrılır: örneğin Dart menzilli silah sınıfındadır ama Cephane özelliği taşımadığı için mühimmat tüketmez.

## Uygulama

### 1. Ortak saf kural çekirdeği

`equipment2014/equipment-rules.v1.cjs` içine aşağıdaki yardımcılar eklendi:

- `weaponAmmunitionFamily`: Cephane özelliği olan silahın istediği mühimmat ailesini belirler.
- `ammunitionFamily`: eşya snapshot'ından mühimmat ailesini tanır.
- `findMatchingWeaponAmmunition`: uygun ve pozitif miktarlı mühimmatı bulur; tek mühimmat varsa yanlış aileyi seçmez.
- `hasHeavyWeaponSmallWielderDisadvantage`: Ağır özelliği ile Küçük boyutunu birlikte değerlendirir.
- `combineAttackRollMode`: avantaj/dezavantajın 2014'teki iptal kuralını uygular.

Tanınan mühimmat aileleri: ok, arbalet oku, üflemeli tüfek iğnesi ve sapan mermisi. Tanınmayan Cephane silahı fail-closed davranır; sistem rastgele başka mühimmat seçmez.

### 2. S-02 saldırı makbuzu

`20261228100000_s02_weapon_property_rules_v1.sql`:

- Silah ve mühimmat, istemcinin bildirdiği seçime güvenmeden güncel S-02 onaylı karakter sayfasından okunur.
- Gerekli mühimmat yoksa `S02_ATTACK_AMMUNITION_REQUIRED`; mühimmat var ama yanlış ailedeyse `S02_ATTACK_AMMUNITION_TYPE_MISMATCH` döner.
- Ağır silah kullanan Küçük karakter için dezavantaj sunucu tarafında belirlenir.
- Bu dezavantaj, zaten uygulanmış zırh yeterliliği dezavantajıyla birleştirilir. İki dezavantaj üst üste eklenmez; GM avantajı varsa biriyle iptal olur.
- Makbuza mühimmat örnek kimliği/aile ve türetilmiş silah dezavantajı yazılır. İstemciden bir dezavantaj bayrağı kabul edilmez.

### 3. V5 Combat Owner içinde atomik mühimmat tüketimi

`20261228110000_v5_consume_weapon_ammunition_v1.sql`:

- Mühimmat, saldırı makbuzu başarıyla V5 Combat Owner'a uygulandığında tüketilir.
- İsabet veya ıskalama, tüketimi değiştirmez: her gerçek saldırı denemesinde bir mühimmat harcanır.
- Tüketim; oyuncu karakteri, S-02 onaylı sayfa, savaşçı sheet snapshot ve resource snapshot üzerinde aynı transaction içinde yapılır.
- Tüketim anında mühimmat örnek kimliği ve mühimmat ailesi yeniden doğrulanır.
- Combat Owner işlemi hata verirse transaction geri alınır; mühimmat kaybolmaz.
- Aynı işlem makbuzu yeniden oynatılırsa Combat Owner duplicate yanıtı verir ve ikinci kez tüketim yapılmaz.

### 4. Standalone arayüz

`s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html` içindeki gömülü kural çekirdeği ayrı kaynak dosyayla birebir eş tutulur. Envanter/GM özeti eksik mühimmatı ve Küçük kullanıcı için Ağır silah dezavantajını gösterir. Eski saldırı düğmesi, istemci tarafında mühimmat yoksa başlatılmaz; üretim saldırı sonucu ve HP uygulamasının otoritesi yine S-02/V5 makbuz zinciridir.

## Kabul testleri

### Birim testleri
`tests/equipment-rules-2014/armor-rules.test.cjs` içinde:
- Cephane özelliği olmayan Dart'ın mühimmat istememesi.
- Yay, arbalet, üflemeli tüfek ve sapan ailelerinin doğru ayrılması.
- Bilinmeyen aile, eksik mühimmat, yanlış aile ve tükenen mühimmatın reddedilmesi.
- Küçük/Ağır dezavantajı ve avantaj-dezavantaj iptali.
- Standalone içine gömülü kural çekirdeğiyle birebirlik.

### PostgreSQL/V5 kabul testi
`tests/gm-v5-core-01a/s02-weapon-attack-receipts.sql` içinde:
1. Küçük Buçukluk karakter için Ağır Arbalet saldırısı hazırlanır.
2. Mühimmat yoksa zar makbuzu üretilmeden saldırı reddedilir ve eylem bütçesi harcanmaz.
3. Yalnız ok olduğunda arbalet saldırısı reddedilir.
4. Arbalet oku olduğunda makbuz doğru mühimmat örneğine bağlanır.
5. GM avantajı ile Ağır silah dezavantajı birbirini iptal eder.
6. Hedef ZS'si ıskalamayı garanti edecek şekilde seçilir; Combat Owner ıskalama sonucu verir ama bir arbalet oku tüketir.
7. Oyuncu kaydı, S-02 onaylı sayfa, savaş sheet snapshot ve resource snapshot üzerinde miktar birer azalır.
8. Aynı makbuz tekrar uygulandığında mühimmat ikinci kez harcanmaz.

## Bilinçli olarak bu sürümde olmayanlar

Bu değişiklikler aşağıdaki özelliklerin tamamlandığı anlamına gelmez:

- Kurmalı (Loading) özelliğinin Ekstra Saldırı ile etkileşimi.
- Normal/uzun menzil ayrımında dezavantaj ve maksimum menzil reddi.
- Düşman 5 fit yakınındayken menzilli saldırı dezavantajı.
- Fırlatma özelliğinin menzili ve kuvvet/çeviklik değiştiricisi; doğaçlama silahlar; erişim; silah değiştirme eylem ekonomisi.
- Bu kuralların hepsi için V5 encounter konum/mesafe projeksiyonu henüz mevcut değil. Yetkili konum verisi olmadan mesafe dezavantajı uydurulmaz.

## Geçiş güvenliği

- Canlı Supabase veritabanına, üretim odalarına veya karakter kayıtlarına dokunulmadı.
- İki SQL migration yalnızca bu dalda hazırlanmıştır; canlıya uygulanmadı.
- S-02 ve V5 değişiklikleri CI'nin izole PostgreSQL 17 fixture'ında sınanacaktır.
- Main'e birleştirme, bütün ilgili GitHub Actions işleri başarılı olduktan sonra yapılmalıdır.
