# D&D 5e 2014 — Cephane Özelliği ve Atomik Mühimmat Tüketimi V1

**Tarih:** 2026-12-28  
**Hedef:** `main`  
**Kapsam:** 2014 PHB Cephane özelliği, doğru mühimmat ailesi doğrulaması ve S-02/V5 saldırı makbuzu ile atomik mühimmat tüketimi.

## Kanonik kaynak

- 5eTürkçe Quick Reference: https://kanguen.github.io/quickreference.html#quickreference,0
- Kanguen temel eşya kataloğu: https://github.com/kanguen/kanguen.github.io/blob/master/data/basicitems.json

Kanguen PHB temel kataloğunda sekiz cephane kaydı vardır: tekil/yığın ok, tekil/yığın üflemeli tüfek iğnesi, tekil/yığın arbalet oku, tekil/yığın sapan mermisi. Katalog kaydı oluşturulurken özgün `weaponSourceName` korunur. Ekranda gösterilen Türkçe isim, kuralların kimliği olarak kullanılmaz.

## 2014 kural ayrımı

Bir silahın menzilli silah türünde olması tek başına mühimmat gerektirmez. Mühimmat gereksinimi 2014 PHB'deki **Cephane (Ammunition)** özelliğiyle belirlenir. Dolayısıyla Dart (Menzilli silah türünde, Fırlatma özelliği) Cephane özelliği yoksa mühimmat tüketmez. Cephane özelliği olan silahlar ise kendi ailelerine ait mühimmatı kullanır.

Eşleştirme aileleri:

| Silah | Gerekli mühimmat |
|---|---|
| Uzun/Kısa Yay | Ok |
| Arbaletler | Arbalet Oku |
| Üflemeli Tüfek | Üflemeli Tüfek İğnesi |
| Sapan | Sapan Mermisi |

Bilinmeyen Cephane silahı fail-closed davranır; başka bir mühimmat stoğu rastgele seçilmez.

## Kod değişiklikleri

### Ortak kurallar

`equipment2014/equipment-rules.v1.cjs` şu saf yardımcıları sağlar:

- `weaponAmmunitionFamily`
- `ammunitionFamily`
- `findMatchingWeaponAmmunition`
- `normalizedEquipmentName`

Mevcut ana dal Heavy weapon/Small karakter kuralları ve `resolveAttackRollMode` korunmuştur; tekrar tanımlanmamıştır.

### Standalone kullanıcı arayüzü

`s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html` içinde:

- Eski tek mühimmat varsa onu her silaha verme geri dönüşü kaldırıldı.
- Mühimmat gereksinimi yalnız `A` özelliğine bağlandı; Dart benzeri `R` tür kodları tek başına mühimmat gerektirmez.
- Envanter özeti doğru mühimmatın bulunmadığını gösterir.
- Eski saldırı düğmesi de gerekli mühimmat yoksa zar akışını başlatmaz.
- Üretim HTML'sine gömülen ortak kural modülü kaynak dosyayla birebir eş tutulur.

Legacy `dnd_roll_dice` saldırı düğmesi S-02 geçişinde kapalıdır; bu PR onu üretim saldırısının otoritesi olarak sunmaz. Gerçek saldırı, S-02 makbuzu ve V5 Combat Owner zincirindedir.

### S-02 sunucu doğrulaması

`20261228100000_s02_ammunition_property_v1.sql`:

- Silahın Cephane özelliğini ve aile bilgisini, GM onaylı güncel karakter sayfasındaki ekipman snapshot'ından türetir.
- Doğru ailede ve pozitif stoğa sahip mühimmat örneğini bulur.
- Mühimmat yoksa `S02_ATTACK_AMMUNITION_REQUIRED`, başka bir aile varsa `S02_ATTACK_AMMUNITION_TYPE_MISMATCH`, desteklenmeyen silah ailesinde `S02_ATTACK_AMMUNITION_FAMILY_UNSUPPORTED` verir.
- Saldırı makbuzuna gereken aile, örnek kimliği ve kaynak adını yazar.
- İstemciden mühimmat örnek kimliği, aile veya kural bayrağı kabul etmez.
- Ana dalda zaten bulunan 2014 Heavy/Small ve zırh dezavantajını silmez; aynı saldırı makbuzuna ekler.

### V5 Combat Owner atomik tüketimi

`20261228110000_v5_consume_weapon_ammunition_v1.sql`:

- Mühimmat zar isteği oluşturulurken harcanmaz.
- S-02 imzalı saldırı makbuzu V5 Combat Owner tarafından başarıyla uygulandıktan sonra, aynı PostgreSQL transaction'ında bir adet harcanır.
- 2014 kuralı gereği isabet ve ıskalama aynı şekilde bir mühimmat tüketir.
- Örnek kimliği, kategori, aile ve mevcut miktar tüketim anında yeniden kontrol edilir.
- Tüketim oyuncu karakteri, S-02 onaylı sayfa, savaşçı sheet snapshot ve resource snapshot üzerinde aynı transaction'da güncellenir.
- Herhangi bir yazma başarısız olursa tüm transaction geri alınır; mühimmat kaybolmaz.
- Duplicate makbuz doğrudan duplicate sonuç verir ve ikinci kez tüketim yapmaz.

## Kabul testleri

### Birim testleri
`tests/equipment-rules-2014/armor-rules.test.cjs` içine eklenen kontroller:

- Dart'ın Cephane özelliği olmadan mühimmat istememesi.
- Yay, arbalet, üflemeli tüfek ve sapan ailelerinin Kanguen kaynak adlarına göre eşleşmesi.
- Türkçe adların normalizasyonu.
- Yalnızca tek yanlış mühimmat stoğu olduğunda sessiz fallback yapılmaması.
- Eksik, yanlış ailede veya tükenmiş mühimmatın reddi.
- Küçük/Ağır avantaj-dezavantaj çözümlemesinin mevcut ortak motora dayanması.
- Gömülü modül ile kaynak dosyanın eşleşmesi ve UI guard'ı.

### İzole PostgreSQL 17 / V5 kabul testi
`tests/gm-v5-core-01a/s02-weapon-attack-receipts.sql` içinde:

1. Küçük Buçukluk karaktere Ağır Arbalet verilir.
2. Mühimmat yokken saldırı reddedilir; eylem hakkı tüketilmez.
3. Yalnız ok varken arbalet saldırısı reddedilir.
4. Arbalet oku eklendiğinde onaylı S-02 makbuzu doğru örneği/aileyi taşır.
5. GM avantajı ve sunucu türevi Small+Heavy dezavantajı birbirini götürür; tek d20 atılır.
6. Test hedefi saldırının ıskalamasını sağlar; V5 Combat Owner buna rağmen bir arbalet oku harcar.
7. Oyuncu, onaylı sayfa, combat sheet snapshot ve resource snapshot miktarlarının dördü de aynı biçimde azalır.
8. Aynı makbuz tekrar uygulandığında duplicate sonucu döner ve mühimmat ikinci kez harcanmaz.

## Açık kalan silah kuralları

Bu PR aşağıdakileri tamamlamaz ve tamamlandı iddiası taşımaz:

- Kurmalı (Loading) özelliğinin Ekstra Saldırı ile etkileşimi.
- Normal/uzun menzil sınırları ve uzun menzilde dezavantaj.
- Düşman 5 fit yakınındayken menzilli saldırı dezavantajı.
- Fırlatma menzili/özellik değiştiricisi, Erişim, Doğaçlama Silahlar ve silah değiştirme eylem ekonomisi.

Bunlar yetkili V5 encounter konum/mesafe ve tur ekonomisi projeksiyonlarına dayanmalıdır; istemci veya GM metninden uydurulmaz.

## Güvenlik ve geçiş

- Canlı Supabase projesine, odalara veya karakter kayıtlarına dokunulmadı.
- İki yeni migration yalnızca bu dalda hazırlandı ve GitHub Actions'ın izole PostgreSQL 17 fixture'ında çalıştırılacak.
- Main'e birleştirme öncesi hem ana CI hem V5 CORE-01A PostgreSQL kabul iş akışı başarılı olmalıdır.
