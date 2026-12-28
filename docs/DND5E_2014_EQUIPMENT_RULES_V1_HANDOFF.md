# D&D 5e 2014 Ekipman Kural Çekirdeği — V1 Devir Kaydı

**Tarih:** 2026-12-28  
**Dal:** `feature/equipment-rules-v1-armor`  
**Kapsam:** EQ-ARM-001–005'in ilk uçtan uca zırh dilimi  
**Kanonik kurallar:** D&D 5e 2014 / Kanguen 5eTürkçe  
**PR:** https://github.com/RazielSekai/gm-masasi-cloud/pull/63

## Yapılan değişiklikler

1. `equipment2014/equipment-rules.v1.cjs` saf/deterministik kural çekirdeği eklendi. Üretim standalone HTML içinde aynı kaynak işaretli blokla gömülü; test, kopyaların birebir eşitliğini doğrular.
2. Standalone zırh AC'si çekirdeğe bağlı:
   - Hafif: tam Çeviklik değiştiricisi.
   - Orta: en fazla +2; negatif Çeviklik değiştiricisi korunur.
   - Ağır: Çeviklik değiştiricisi uygulanmaz.
3. Ağır zırh Kuvvet gereksinimi cezası (10 fit yürüme hızı) ortak kural çekirdeğine bağlı. Mithral `ignoreStrengthRequirement` ve ırksal ağır zırh hız istisnası dikkate alınır.
4. Kanguen temel katalog `strength` ve `stealth` alanları item tanımına, envanter snapshot'ına ve GM_UPDATE aktarımına taşınır.
5. S-02 için sunucu taraflı migration eklendi:
   - Güncel kayıtlı envanterden kuşanılmış zırh/kalkanı okur.
   - Sınıf ve açık yeterliliklerle uyumu belirler.
   - Yeterliliği olmayan zırh/kalkanın Kuvvet/Çeviklik kontrolleri, kurtarmaları ve saldırı zarları için dezavantaj üretir.
   - Zırhın Gizlenme dezavantajını ve Mithral istisnasını DEX/Gizlenme zarına bağlar.
   - Kural sonucu sunucuda hesaplanır; istemciden gelen avantaj/dezavantaj talebine güvenilmez.
6. S-02 silah saldırısı makbuzu için ayrı migration eklendi. Bu migration V5 S-02 weapon-attack RPC kurulduktan sonra çalıştırılır. Zırh yeterliliği kaynaklı dezavantaj, saldırı için önceden verilmiş avantajı normal zar durumuna indirir; aksi durumda dezavantaj uygular.
7. S-02 inisiyatif makbuzu okuyucusu için ek migration eklendi. `normal`, `advantage` ve `disadvantage` kipleri yalnızca D20 sayısı ve seçilmiş doğal değer matematiksel olarak doğrulanırsa kabul edilir. Dezavantajda en düşük, avantajda en yüksek doğal zarın seçildiği doğrulanır; böylece zırh kaynaklı dezavantajlı inisiyatif V5 karışık PC/NPC savaş başlatma zincirine girebilir.
8. Standalone büyü seçimi ve hamle gönderimi, zırh/kalkan yeterliliği yoksa büyü taslağını reddeder ve gönderimde tekrar kontrol eder.

## Test ve kabul kanıtları

### Node / standalone testleri

`tests/equipment-rules-2014/armor-rules.test.cjs` temel AC, Mithral, Kuvvet cezası, zırh yeterliliği, Stealth ve standalone parity testlerini içerir. Ayrıca büyü hazırlama ve hamle gönderiminde iki ayrı yeterlilik kontrolünün mevcut olduğunu doğrular.

### S-02 PostgreSQL kabul testi

`tests/gm-v5-core-01a/s02-armor-roll-rules.sql` şu durumları gerçek S-02 GM zar RPC'si üzerinden doğrular:

- Yeterliliği olmayan Sihirbaz + hafif zırh/kalkan: STR/DEX iki zar ile, CON tek zar.
- Yeterliğe sahip Düzenbaz + Dolgu Zırh: zırh yeterlilik cezası yok; Gizlenme dezavantajı var.
- `noStealthDisadvantage` Mithral etkisi Gizlenme dezavantajını kaldırır.
- Yalnızca yeterliliği olmayan kalkan da ceza ve büyü engeli üretir.
- `tüm zırhlar` yeterliliği tek başına kalkan yeterliliği vermez; açık `kalkan` yeterliliği ayrı tanınır.
- Sınıflandırması bilinmeyen zırh fail-closed davranır.
- D20 makbuz doğrulayıcısı normal/avantaj/dezavantaj kiplerinde zar sayısını ve seçilen doğal sonucu doğrular; yanlış seçilmiş doğal zar veya eksik zar dizisini reddeder.
- İnisiyatif okuyucusu, izin anındaki revision'ı korurken güncel karakterin GM-onaylı seviye/yetenek imzasını karşılaştırır; envanter değişikliği tek başına zar makbuzunu kilitlemez.
- Zırh yeterliliği olmayan Sihirbazın DEX inisiyatif zarında iki D20 atılır ve en düşük sonuç seçilir; V5 inisiyatif makbuzu okuyucusu bu sunucu makbuzunu `ready` olarak kabul eder.
- Test kendi transaction'ını `ROLLBACK` ile kapatır; daha sonraki makbuz testlerine yapay zar veya karakter değişikliği bırakmaz.

### V5 silah saldırısı kabul testi

`tests/gm-v5-core-01a/s02-weapon-attack-receipts.sql`, zırh yeterliliği olmayan Sihirbazın saldırı işaretçisi avantaj verse dahi sunucu tarafından normal (tek D20) saldırı zarı atıldığını, makbuzda `armor_rule_disadvantage=true` döndüğünü ve silahın açıkça tanımlanmış ayrı yeterliliğinin korunduğunu doğrular. Karakterin onaylı snapshot'ı savaş kurulmadan önce hazırlanır; Combat Owner revision kontrolü test uğruna gevşetilmez.

## Bilinçli sınırlar

- Büyü engeli karakter arayüzündeki büyü seçimi ve hamle gönderimi noktasında çift kontrol edilir. Bu dalda tam sunucu taraflı büyü çözümleyici/atış sahibi henüz bulunmadığı için, oyuncunun büyü panelini kullanmadan sohbet alanına elle büyü metni yazması ayrı bir sunucu tarafından reddedilmiş büyü işlemi sayılmaz. Gerçek büyü motoru/Combat Owner bağlantısı tamamlandığında bu kural aynı sunucu kural çekirdeğine bağlanmalıdır.
- Zırh giyme/çıkarma süreleri ve kampanya zamanı bağlantısı henüz uygulanmadı.
- Bu değişiklik, weapon attack receipt -> Combat Owner -> HP işleminin V5 üretim kapısının tamamını kanıtlamaz; mevcut savaş testleri yalnızca kendi test fixture'ında doğrulama sağlar.
- Zırh kurallarının bütün karakter sınıfları/alt sınıfları, özel eğitimler ve homebrew yeterlilikleri için kapsamı ayrı kabul testleriyle genişletilmelidir.

## Güvenlik ve geçiş

- Migration'lar yalnızca repository'ye eklendi ve izole CI PostgreSQL fixture'larında deneniyor; canlı Supabase'e uygulanmadı. S-02 initiative receipt read patch'i `20261226015000` ve pending roll projection migration'ından sonra fixture'a yüklenir. S-02 silah saldırısı patch'i ise V5 attack RPC kurulduktan sonra V5 mixed fixture'ında çalıştırılır.
- Canlı oda, karakter veya envanter verisi değiştirilmedi.
- V4/V5 kayıt şeması kaldırılmadı; migration mevcut JSONB envanter snapshot'ını okur.
- Üretim standalone HTML branch içinde güncellendi; `main` dalına henüz birleştirilmedi.

## Kaynak izi

- Kanguen Quick Reference: https://kanguen.github.io/quickreference.html#quickreference,0
- Temel ekipman JSON: https://github.com/kanguen/kanguen.github.io/blob/master/data/basicitems.json
- Denetlenen temel ekipman Git blob SHA: `89792673abd8e1eee95d1790e88023820765940e`
- Ön denetim: [DND5E_2014_EQUIPMENT_RULE_AUDIT_V1.md](DND5E_2014_EQUIPMENT_RULE_AUDIT_V1.md)
