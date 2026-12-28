# D&D 5e 2014 — Servet, Masraflar ve Başlangıç Parası V1

**Tarih:** 2026-12-28  
**Dal:** `feature/equipment-rules-v1-economy-reference`  
**Kanonik kaynak:** Kanguen 5eTürkçe Quick Reference / D&D 5e 2014

## Kanguen kaynak verisi

- Quick Reference: https://kanguen.github.io/quickreference.html#quickreference,0
- Kaynak JSON: https://github.com/kanguen/kanguen.github.io/blob/master/data/quickreference.json
- Okunan Git blob SHA: `584120bf97003eccf2f4bf5a515a34873b3b87f0`
- Normalize edilmiş katalog: `equipment2014/kanguen-economy-catalog.v1.json`

Katalog, kaynaktaki hücre metinlerini ve boş fiyatları korur:

| Bölüm | Tablo | Satır |
|---|---|---:|
| Servet | Standart Takas Oranları | 5 |
| Masraflar | Yaşam Tarzı Masrafları | 7 |
| Masraflar | Yiyecek, İçecek ve Konaklama | 24 |
| Masraflar | Hizmetler | 9 |
| Başlangıç Ekipmanı | Sınıfa Göre Başlangıç Parası | 12 |
| **Toplam** | **5 tablo** | **57** |

Boş fiyat hücrelerine fiyat uydurulmaz. “Mil başına” gibi oranlı bedeller, sabit toplam ücret gibi ayrıştırılmaz. “10 gp minimum” gibi asgari tutar ifadeleri düz fiyat olarak parse edilmez; kaynak metni olduğu gibi kalır.

## Kural çekirdeği

`equipment2014/equipment-rules.v1.cjs` şu saf yardımcıları içerir:

- `coinValueInCopper(currency)`: cp/sp/ep/gp/pp miktarlarını standart takas oranına göre bakır eşdeğerinde değerlendirir.
- `parseCoinPriceToCopper(text)`: yalnızca tek ve açık bir kupür/fiyat metnini parse eder; eksik, oranlı veya ek koşul içeren metinler için `null` döndürür.
- `formatCopperValue(copper)`: toplam değerin gösterimsel kupür ayrımını üretir.

Standart değerler: 1 cp = 1 cp; 1 sp = 10 cp; 1 ep = 50 cp; 1 gp = 100 cp; 1 pp = 1.000 cp.

Bu hesaplar yalnızca **değer karşılaştırmasıdır**. Karakterin mevcut kupürleri otomatik bozdurulmaz veya başka kupürlere dönüştürülmez. Para ağırlığı ayrı kural olarak 50 madeni para = 1 lb hesabıyla devam eder.

## Uygulama ve para güvenliği

Standalone envanter arayüzünde Kanguen ekonomi tabloları salt okunur bir referans bölümünde gösterilir. Altın kesesi bütün kupürleri ve bakır eşdeğerini gösterir. Oyuncunun para miktarını değiştirebileceği bir `data-inventory-currency` alanı yoktur; para bakiyesi UI'dan doğrudan düzenlenmez.

Para hareketlerinin sunucu otoritesi bu PR'da yeniden yazılmadı; mevcut V4 sistemi kullanılır:

- Ana üretim migrasyonu: `supabase/migrations/20261223000006_gm_update_v4_core.sql`
- Para defteri: `public.dnd_currency_ledger`; tablo doğrudan `anon` ve `authenticated` rollerine açılmaz.
- Karakter kaydetme tetikleyicisi, oyuncu kayıt yoluyla para bakiyesinin değiştirilmesini reddeder.
- GM_UPDATE_V4 `currency_ops` işlem kimliği, neden, oda içi oyuncu, kupür ve bakiye kontrollerini sunucuda doğrular.
- Alışveriş (`purchase`) aynı oyuncu ve `bundle_id` ile eşya ekleme (`inventory_ops.add)) gerektirir.
- Satış (`sale`) aynı oyuncu ve `bundle_id` ile eşya çıkarma (`inventory_ops.remove`) gerektirir.
- Para ve eşya tek V4 işlem akışında uygulanır; hata/yetersiz bakiye halinde PostgreSQL transaction geri alınır.

İzole kabul testleri:
- `tests/gm-update-v4-postgres/acceptance.sql`: doğrudan karakter kaydından bakiye değiştirme engeli, yetersiz bakiye, ledger, tekrar/işlem kimliği ve atomik geri alma.
- `tests/gm-v4-orchestrator/v4-adapter.test.mjs`: istemci/ara katman `currency_ops` biçim denetimi.

Yaşam tarzı ve hizmet bedeli gibi fiziksel eşya eklemeyen harcamalarda mevcut `currency_ops` debit işlemi ve açıklama/not alanı kullanılabilir. Bu sürüm bu harcamaları otomatik başlatmaz veya bir takvim/süre boyunca kendiliğinden tahsil etmez.

## Başlangıç parası

Sınıfa göre başlangıç parası, kaynakta yer aldığı zar ifadesiyle gösterilir (ör. `4d4 × 10 gp`). Bu sürüm zar atıp bakiyeye otomatik ödeme yapmaz. D&D 5e 2014 karakter oluşturma tercihi olan başlangıç ekipmanı veya başlangıç parası seçimi GM/karakter oluşturma akışında ayrı ele alınır; kaynak tablosu tek başına otomatik seçim yapmaya yetmez.

## Sınırlar

- Bu PR tam alışveriş sepeti veya oyuncu self-service mağaza ekranı eklemez.
- Kataloğu görmek, satın alma işlemi uygulandığı anlamına gelmez; gerçek alışveriş için GM'nin V4 `currency_ops` ve eşleşen `inventory_ops` paketi gerekir.
- Boş fiyatlı veya oranlı kalemler otomatik tutara dönüştürülmez.
- Otomatik yaşam tarzı/konaklama tahsilat takvimi yoktur.
- Canlı Supabase, canlı migration, oda, karakter veya para bakiyesi değiştirilmedi.

Önceki ekipman dilimleri:
- [Ekipman kural denetimi](DND5E_2014_EQUIPMENT_RULE_AUDIT_V1.md)
- [Katalog ve taşıma kapasitesi](DND5E_2014_EQUIPMENT_CATALOG_CAPACITY_V1.md)
- [Kap içeriği ve kapasite doğrulaması](DND5E_2014_CONTAINER_STORAGE_V1.md)
