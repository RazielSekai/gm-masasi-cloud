# D&D 5e 2014 Ekipman Kural Çekirdeği — V1 Devir Kaydı

**Tarih:** 2026-12-28  
**Dal:** `feature/equipment-rules-v1-armor`  
**Kapsam:** İlk zırh kuralı dilimi (EQ-ARM-001–005'in uygulanabilir bölümü)  
**Kanonik kural kaynağı:** D&D 5e 2014 / Kanguen 5eTürkçe

## Yapılan değişiklikler

1. `equipment2014/equipment-rules.v1.cjs` altında saf ve deterministik bir kural çekirdeği eklendi. Aynı dosyanın içeriği üretim standalone HTML dosyasına işaretli bir blok olarak gömülüdür; regresyon testi iki kopyanın birebir aynı kalmasını denetler.
2. Üretim HTML'sindeki zırh AC hesabı bu çekirdeğe bağlandı:
   - Hafif zırh: tam Çeviklik değiştiricisi.
   - Orta zırh: en fazla +2; negatif Çeviklik değiştiricisi korunur.
   - Ağır zırh: Çeviklik değiştiricisi uygulanmaz.
3. Ağır zırhın Kuvvet gereksinimi hareket cezası kural çekirdeğine taşındı. Kuvvet yetersizse yürüme hızı 10 fit azalır; Mithral'in `ignoreStrengthRequirement` etkisi ve mevcut ırksal hız istisnası bu cezayı kaldırır.
4. Kanguen `basicitems.json` kayıtlarındaki `strength` ve `stealth` alanları temel ekipman tanımına aktarılır. Aynı alanlar GM_UPDATE envanter snapshot'ında da korunur. Böylece sunucuya gönderilen eşya örneği bu kural metaverisini kaybetmez.
5. Zırhın Gizlenme dezavantajı ve Mithral'in `noStealthDisadvantage` istisnası GM ekipman özetine yansıtılır.
6. Zırh/kalkan yeterliliği, ilgili Kuvvet/Çeviklik zarlarında dezavantaj ve büyü yapma engeli için ortak kural çözümleyicisi eklendi.

## Testler

`tests/equipment-rules-2014/armor-rules.test.cjs` şu davranışları kapsar:

- Hafif, orta ve ağır zırh AC formülleri.
- Orta zırhta negatif Çeviklik değiştiricisi.
- Ağır zırh Kuvvet gereksinimi ve 10 fit ceza.
- Mithral ve ırksal hız istisnaları.
- Zırh Gizlenme dezavantajı ve Mithral istisnası.
- Zırh/kalkan yeterliliği, STR/DEX d20 dezavantaj kapsamı ve büyü engeli.
- Üretim HTML'si ile kaynak kural çekirdeğinin birebir eşleşmesi.
- Kanguen zırh metaverisinin dönüştürücü ve snapshot içinde korunması.

Yerel kaynak çekirdeği testleri 14/14 geçti. HTML sözleşme testleri GitHub CI çalışma alanında tam standalone dosyası mevcut olduğunda ayrıca çalışır.

## Bilinçli olarak tamamlanmamış işler

Bu dal, zırh kurallarının tamamının uçtan uca uygulandığı anlamına gelmez.

- `armorDisadvantageForRoll` saf kural API'si hazır; ancak S-02 yetenek kontrolü, kurtarma zarı ve saldırı makbuzu yollarına henüz bağlanmadı.
- Yeterliliği olmayan zırh/kalkan için büyü engeli API'de tanımlı; büyü kullanma/atma giriş noktasında henüz zorlanmıyor.
- Gizlenme dezavantajı GM ekipman özetinde görünür; otomatik Gizlenme zarına henüz eklenmiyor.
- Zırh giyme/çıkarma süreleri ve kampanya zamanı bağlantısı bu dilimde ele alınmadı.
- Bu değişiklikler silah saldırısı, HP yazımı, S-02 makbuzları veya V5 canlı oynanabilirlik kapısını değiştirmez.

## Güvenlik ve geçiş

- Supabase migration, Edge Function, canlı veritabanı, oda veya karakter verisi değiştirilmedi.
- V4/V5 veri şeması ve mevcut envanter alanları kaldırılmadı.
- Üretim HTML dosyası güncellendi; main dalına henüz birleştirilmedi.
- Ana CI, bu kural test dosyasını PR akışında çalıştıracak şekilde genişletildi.

## Kaynak izi

- Kanguen Quick Reference: https://kanguen.github.io/quickreference.html#quickreference,0
- Temel ekipman JSON: https://github.com/kanguen/kanguen.github.io/blob/master/data/basicitems.json
- Denetim sırasında okunan temel ekipman Git blob SHA: `89792673abd8e1eee95d1790e88023820765940e`
- Ön denetim: [DND5E_2014_EQUIPMENT_RULE_AUDIT_V1.md](DND5E_2014_EQUIPMENT_RULE_AUDIT_V1.md)
