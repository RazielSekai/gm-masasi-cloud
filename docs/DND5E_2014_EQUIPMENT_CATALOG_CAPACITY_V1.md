# D&D 5e 2014 — Sıradan Ekipman Kataloğu ve Taşıma Kapasitesi V1

**Tarih:** 2026-12-28  
**Dal:** `feature/equipment-rules-v1-catalog-capacity`  
**Kapsam:** Kanguen Quick Reference ekipman kataloğu, standart taşıma kapasitesi, para ağırlığı ve envanter görünümü.

## Kanonik kaynak

- Kanguen 5eTürkçe Quick Reference: https://kanguen.github.io/quickreference.html#quickreference,0
- Kaynak JSON: https://github.com/kanguen/kanguen.github.io/blob/master/data/quickreference.json
- Okunan kaynak blob SHA: `584120bf97003eccf2f4bf5a515a34873b3b87f0`
- Kurallar: D&D 5e 2014. 2024 kuralları bu pakete karıştırılmadı.

## Katalog kapsamı

`equipment2014/kanguen-equipment-catalog.v1.json` dosyası Kanguen'in Türkçe tablo adlarını koruyarak normalize edilmiştir.

| Katalog grubu | Kayıt |
|---|---:|
| Macera tertibatı | 101 |
| Aletler | 36 |
| Ticari mallar | 13 |
| Binekler | 8 |
| Binek ekipmanı / koşum | 14 |
| Su araçları | 6 |
| **Toplam** | **178** |

Ayrıca 13 kap kapasitesi kaydı vardır. Kapasiteler, mümkün olduğu yerde mevcut eşya kayıtlarına bağlanmıştır. Kaynak fiyat veya ağırlık belirtmiyorsa alan uydurulmamıştır. Temel `basicitems.json` kaynağında zaten bulunan mühimmat bu katalogda tekrar üretilmemiştir. Tablo başlıkları eşya olarak eklenmemiştir.

Katalog açıklamaları Quick Reference içindeki adlandırılmış girişlerden eşleştirilmiştir. Mevcut 178 eşyanın 49'unda eşya özelinde açıklama metni doğrudan eşleşmiştir; diğerleri için tablo fiyat/ağırlık/veri satırı korunur. Bu, dokuz ekipman alt bölümünün tüm serbest metin kurallarının eksiksiz aktarılması anlamına gelmez.

## Taşıma kapasitesi

Saf kural çekirdeği `equipment2014/equipment-rules.v1.cjs` içine aşağıdaki standart D&D 5e 2014 hesapları eklenmiştir:

- Standart taşıma kapasitesi: Kuvvet × 15 lb.
- İtme, çekme ve kaldırma sınırı: Kuvvet × 30 lb.
- Boyut çarpanları: Minik ×0,5; Küçük/Orta ×1; Büyük ×2; Çok Büyük ×4; Devasa ×8.
- Para ağırlığı: 50 madeni para = 1 lb.
- İsteğe bağlı Encumbrance eşikleri ve hız/dezavantaj sonuçları ayrı hesaplanır, ancak uygulamada varsayılan olarak kapalıdır.

Kişisel yük hesabından binek varlığının kendisi, su/çekili araçlar ve binek zırhının ağırlık çarpanı çıkarılır. Bineğin taşıma kapasitesi katalogda ayrı alan olarak görünür; bu sürüm binek için taşınan yük toplamını otomatik hesaplamaz.

## Entegrasyon

- Standalone HTML, Kanguen katalog JSON'unu diğer ekipman kaynaklarıyla birlikte yükler. Yeni katalog URL'si `main` dalındaki normalize JSON dosyasını okur; bu nedenle PR merge edilmeden üretim URL'si kullanılmamalıdır.
- Envanterde Macera tertibatı, Aletler, Ticari mallar, Binekler, Binek ekipmanı ve Su araçları için ayrı kategori filtreleri vardır.
- Kap hacmi/ağırlık sınırı ve binek/araç hızı/taşıma kapasitesi eşya satırlarında gösterilir.
- Karakter envanteri ve GM ekipman özeti kişisel taşıma miktarı, kapasite, kalan yük ve itme/çekme/kaldırma sınırını gösterir.
- Ağırlığı kaynaktan belirlenemeyen kişisel eşya sayısı ayrı uyarı olarak gösterilir; toplam bilinen ağırlığın alt sınır olduğu açıkça belirtilir.
- GM_UPDATE envanter snapshot'ı katalog grubu, kap kapasitesi, binek/araç alanları ve taşıma modu metaverisini korur.
- Standalone HTML içinde gömülü kural çekirdeğinin kaynak dosyayla birebir aynı olması regresyon testiyle denetlenir.

## Testler

`tests/equipment-rules-2014/armor-rules.test.cjs` zırh kuralları testlerine ek olarak taşıma, boyut, para ağırlığı, binek/araç hariç tutma, katalog sayıları, kaynak SHA, kap kapasitesi, binek hızı/taşıma kapasitesi, su aracı hızı ve snapshot entegrasyonu testlerini içerir.

PR #65 üzerinde `GM Masası Main CI` ve `S-02 isolated SQL tests` iş akışlarının tüm işleri başarılı tamamlandı. Katalog/taşıma testleri ile standalone HTML sözdizimi, S-02 izole SQL, yetkilendirme/makbuz ve tarayıcı kimlik doğrulama kontrolleri yeşil geçti. PR 28 Aralık 2026 tarihinde `main` dalına birleştirildi; merge commit: `f6b98932c155636dd4235b3500759954ce3f0c86`.

## Bilinçli sınırlar

Bu paket aşağıdaki davranışları tamamlanmış saymaz:

- Bir kabın içine hangi eşyanın yerleştirildiğini tutan iç içe envanter/kap ilişkisi.
- Kap hacmi ve ağırlık sınırının eşya eklerken otomatik reddedilmesi.
- Ağırlık aşımının eylem, hareket veya zar girişlerinde engellenmesi. Standart taşıma sınırı arayüzde raporlanır; isteğe bağlı Encumbrance otomatik açılmaz.
- Bineğin taşıdığı yükün, heybe/yük/eşya bazında toplanması ve taşıma limitine karşı doğrulanması.
- Araç, binek ve taşıma işlemlerinin sahne/seyahat motorunda otomatik simülasyonu.
- Yaşam tarzı, hizmetler, yiyecek/konaklama masrafları, alışveriş ve para işlemlerinin tam ekonomi akışı.
- Quick Reference'taki diğer Playing the Game, Combat ve Adventuring menülerinin eksiksiz kural entegrasyonu.

Supabase migration, Edge Function, canlı oda, karakter veya para bakiyesi değiştirilmedi. Canlı veritabanına dokunulmadı.

## İlişkili önceki temel

- [Zırh Kuralları V1 Handoff](DND5E_2014_EQUIPMENT_RULES_V1_HANDOFF.md)
- [Ekipman Kuralları Denetimi V1](DND5E_2014_EQUIPMENT_RULE_AUDIT_V1.md)
