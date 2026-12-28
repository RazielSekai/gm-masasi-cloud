# D&D 5e 2014 — Ağır Silah / Küçük Boyut Kuralı (V1)

**Tarih:** 2026-12-28  
**Dal:** `feature/equipment-rules-v1-heavy-weapon-size`  
**Hedef:** PR incelemesi; henüz `main`e birleştirilmedi  
**Kapsam:** 2014 PHB Ağır silah özelliğinin S-02 oyuncu saldırı makbuzuna sunucu taraflı bağlanması.

## Kural

D&D 5e 2014'te Küçük boyutlu bir yaratık Ağır özelliğine sahip silahla saldırı yaptığında saldırı zarını dezavantajla atar.

Bu uygulama silahın Türkçe görünen adına bakmaz. Kanguen katalog/snapshot verisindeki `H` özelliğini (ve eşdeğer Heavy/Ağır alanını) kontrol eder.

## Uygulama

- Ortak `equipment-rules.v1.cjs` modülüne Heavy özellik çözümleme, Küçük boyut kontrolü ve d20 kip birleştirme yardımcıları eklendi.
- Kaynak modülün aynısı tek dosyalık üretim HTML'sine gömüldü; Node testi birebir eşitliği doğrular.
- Yeni migration `20261228013000_s02_heavy_weapon_size_penalty_v1.sql`, sunucu tarafında onaylı karakterin boyutunu ve saldırı silahının özelliklerini okur.
- Desteklenen temel küçük 2014 soyları: Buçukluk/Halfling, Gnom/Gnome, Goblin ve Kobold. Karakterde açık `size` alanı varsa o alan önceliklidir.
- Boyutu belirlenemeyen özel/ev yapımı soy için boyut tahmin edilmez; sonuç `unknown` olur ve bu kural kendiliğinden uygulanmaz.
- S-02 saldırı makbuzunda GM'nin istediği başlangıç kipi saklanır. Zırh yeterliliği ve Ağır silah/boyut kaynakları birlikte hesaplanır. Bir veya daha fazla dezavantaj kaynağı tek bir dezavantaj oluşturur; başlangıçta avantaj varsa dezavantajla normal zar olur. Birden fazla dezavantaj üst üste zar sayısını artırmaz.
- Makbuz `heavy_weapon_rule_disadvantage` ve `creature_size` denetim alanlarını döndürür.

## Kabul testleri

Node testi: `tests/equipment-rules-2014/weapon-rules.test.cjs`

S-02/V5 entegrasyon testi: `tests/gm-v5-core-01a/s02-weapon-attack-receipts.sql`

Ortak test karakteri artık Küçük bir Buçukluk Sihirbaz ve Ağır özellikli Büyük Kılıç kullanıcısıdır. Mevcut zırh yeterliliği cezası da korunur. Saldırı isteği avantaj talep eder; sunucu zırh ve silah kaynaklı dezavantajı birleştirip normal tek D20 zarına indirger. Test ayrıca şu durumları doğrular:

- Küçük + Ağır silah: dezavantaj.
- Orta boyut + Ağır silah: bu kuraldan dezavantaj yok.
- Küçük + Ağır olmayan silah: bu kuraldan dezavantaj yok.
- Avantaj + en az bir dezavantaj: normal.
- Normal + bir veya daha fazla dezavantaj: tek dezavantaj.
- Zaten dezavantajlı zar: ikinci kaynakla değişmez.

## Bilinçli olarak kapsam dışı

Bu dilim aşağıdaki kuralları tamamladığını iddia etmez:

- Normal/uzun menzil ve uzun menzil dezavantajı.
- Düşman 5 fit içindeyken menzilli saldırı dezavantajı.
- Kurmalı özelliğinin bir eylemdeki saldırı sayısına etkisi ve Ekstra Saldırı ile etkileşimi.
- Mühimmatın zorunlu varlığı, doğru türde eşleşmesi ve saldırı makbuzuyla atomik tüketimi.
- Fırlatılabilir silahın tüm saldırı/hasar/menzil etkileşimleri.
- NPC saldırı makbuzu yolu.

Bu kuralların bir bölümü hedefler arası konum/mesafe ve tam saldırı eylemi sayacı gerektiriyor. Mevcut V5 combatant state konum/mesafe alanı taşımadığı için bu kurallar mesafe verisi olmadan tahmin edilmeyecek.

## Güvenlik / geçiş

- Yalnızca Git dalı ve test dosyaları değiştirildi.
- Canlı Supabase, oda, karakter veya oyun verisine dokunulmadı.
- Migration, V5 mixed fixture iş akışında silah saldırı RPC'si ve zırh kural yamasından sonra uygulanır.
- PR CI geçmeden ve incelenmeden `main`e alınmayacak.

## Kaynak

- Kanguen Quick Reference: https://kanguen.github.io/quickreference.html#quickreference,0
- Kanguen temel ekipman verisi: https://github.com/kanguen/kanguen.github.io/blob/master/data/basicitems.json
- Proje denetim kaydı: [DND5E_2014_EQUIPMENT_RULE_AUDIT_V1.md](DND5E_2014_EQUIPMENT_RULE_AUDIT_V1.md)
